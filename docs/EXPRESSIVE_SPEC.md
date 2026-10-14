# TG Music - Material 3 Expressive restyle spec

Audience: an implementer who should make NO design decisions. Everything below is decided. If something is ambiguous, pick the simplest reading and keep going.

Rules:
- Run `export PATH=/home/claude/.flutter-sdk/bin:$PATH` then `flutter pub get` and `flutter analyze` after each step. Fix every warning/error.
- Do NOT change behaviour or providers. Presentation only. Do not touch `lib/ui/screens/login_screen.dart` field/controller/submit logic (another worker owns it); only the visual items in section 9, applied after that worker finishes.
- Android only. Core Flutter (3.47) has no M3 Expressive components, so the pieces are custom except shapes (package below).

## 0. Research basis and package decision

- The Google Research article (design.google/library/expressive-material-design-google-research) was fetched. Findings used here: 46 studies, 18k+ participants; expressive designs were preferred, key actions were found up to 4x faster; the recipe is color + shape + size + motion + containment: make key actions big and colored, group related items in high-contrast containers, use shape for emphasis but keep established patterns, offer calmer variants. Warns that album art without structure hurt playlist usability, so keep covers in a clear container shape and keep text labels on actions. m3.material.io pages were not fetched (JS-rendered); component specs below (spring tokens, shape scale, button groups, wavy progress, loading indicator, floating toolbar) come from my knowledge of M3 Expressive (May 2025).
- pub.dev searches ("material expressive", "material shapes") returned many packages: material_expressive, material_3_expressive, expressive_loading_indicator, m3e_core, flutter_m3shapes_extended, material_shapes, material_new_shapes, toolbar_m3e, button_m3e, split_button_m3e and others. Verified via pub.dev API:
  - `material_new_shapes` 1.0.0 (Flutter port of androidx.graphics.shapes: `MaterialShapes` (35 shapes incl. cookie4/6/7/9/12Sided, softBurst, pentagon, pill, sunny, oval), `RoundedPolygon`, `Morph`, `.toPath()`). Deps only flutter/meta/vector_math, no conflicts. Last published Jul 2025, small, but the code is a geometry port and works on Flutter 3.47 (compiled and tested in a scratch project). **ADOPT. This is the only new dependency.**
  - `material_3_expressive` 1.1.6 / `m3e_core` 1.1.4 (updated Oct/Sep 2026, new): they pull `material_ui`, `motor`, `dynamic_color` etc. into the tree and would restyle things we do not control; the app already has a dynamic_color/material_ui ColorScheme conversion in app.dart. **DO NOT USE** (dependency risk, too young, we need ~5 widgets).
  - `expressive_loading_indicator` 0.0.1: too young; we write a 60-line version on top of material_new_shapes. **DO NOT USE.**
- Font: no offline-bundled variable font is available in this environment (no download of Google Sans Flex / Roboto Flex possible, and google_fonts fetches at runtime). Typography is therefore weight / size / letter-spacing only on the system Roboto (w700 to w800 is available). Optional later: bundle RobotoFlex.ttf under assets/fonts and set `fontFamily` in `AppTheme.build`.

Step 1: in `pubspec.yaml` under `dependencies:` add `material_new_shapes: ^1.0.0`, then `flutter pub get`. Also change the description line to "Material 3 Expressive music player for audio from your Telegram chats."

## 1. New files (create exactly as given)

The code below was compiled with `flutter analyze` (no issues) and smoke-tested with `flutter test` in a scratch project. Copy verbatim.

### 1.1 `lib/ui/theme/expressive_motion.dart`
Spring curves. `curve.duration` is the settle time; use it as the animation duration. Spatial = movement/size/shape (slight overshoot, never use for opacity: overshoot >1 can break `Opacity`; wrap with `.clamp` or use effects). Effects = color/opacity/morph (no overshoot).
```dart
import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// A [Curve] driven by a damped spring (M3 Expressive motion tokens).
///
/// Use [duration] as the animation duration: the spring is simulated until it
/// settles, and that time is mapped onto t = 0..1. Spatial springs overshoot
/// slightly (damping < 1); effects springs never overshoot (damping = 1).
class SpringCurve extends Curve {
  SpringCurve({required double stiffness, required double damping})
      : _spring = SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: stiffness,
          ratio: damping,
        ) {
    final sim = SpringSimulation(_spring, 0, 1, 0);
    var t = 0.0;
    while (t < 2.0 && !(sim.isDone(t))) {
      t += 1 / 120;
    }
    _settleSeconds = t.clamp(0.15, 2.0);
  }

  final SpringDescription _spring;
  late final double _settleSeconds;

  /// Time the spring needs to settle; pass as the animation duration.
  Duration get duration =>
      Duration(milliseconds: (_settleSeconds * 1000).round());

  @override
  double transformInternal(double t) =>
      SpringSimulation(_spring, 0, 1, 0).x(t * _settleSeconds);
}

/// M3 Expressive spring tokens.
abstract final class ExpressiveMotion {
  // Spatial: movement, size and shape changes. Slight overshoot.
  static final spatialFast = SpringCurve(stiffness: 1400, damping: 0.9);
  static final spatialDefault = SpringCurve(stiffness: 700, damping: 0.9);
  static final spatialSlow = SpringCurve(stiffness: 300, damping: 0.9);

  // Effects: color, opacity. Never overshoot.
  static final effectsFast = SpringCurve(stiffness: 3800, damping: 1);
  static final effectsDefault = SpringCurve(stiffness: 1600, damping: 1);
  static final effectsSlow = SpringCurve(stiffness: 800, damping: 1);
}
```

### 1.2 `lib/ui/theme/expressive_shapes.dart`
Corner scale (`Corners`), segmented-list radius helper, and clippers that clip any child to a `RoundedPolygon` or an animated `Morph` (scalloped/cookie covers).
```dart
import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

/// M3 Expressive corner radius scale.
abstract final class Corners {
  static const double xs = 4, s = 8, m = 12, l = 16, lg = 20, xl = 28, xxl = 48;
  static const double full = 999;
}

/// Radius pattern for a tile in a connected, segmented list: big outer
/// corners, small inner corners.
BorderRadius groupedRadius(int index, int count,
    {double outer = 24, double inner = 6}) {
  final first = index == 0;
  final last = index == count - 1;
  return BorderRadius.vertical(
    top: Radius.circular(first ? outer : inner),
    bottom: Radius.circular(last ? outer : inner),
  );
}

/// Clips a child to a [RoundedPolygon] (normalised to the unit square).
class PolygonClipper extends CustomClipper<Path> {
  const PolygonClipper(this.polygon);
  final RoundedPolygon polygon;

  @override
  Path getClip(Size size) => polygon
      .toPath()
      .transform(Matrix4.diagonal3Values(size.width, size.height, 1).storage);

  @override
  bool shouldReclip(PolygonClipper old) => old.polygon != polygon;
}

/// Clips to a [Morph] at an animated progress (0 = start shape, 1 = end shape).
class MorphClipper extends CustomClipper<Path> {
  MorphClipper(this.morph, this.progress) : super(reclip: progress);
  final Morph morph;
  final Animation<double> progress;

  @override
  Path getClip(Size size) => morph
      .toPath(progress: progress.value.clamp(0.0, 1.0))
      .transform(Matrix4.diagonal3Values(size.width, size.height, 1).storage);

  @override
  bool shouldReclip(MorphClipper old) =>
      old.morph != morph || old.progress != progress;
}
```

### 1.3 `lib/ui/theme/expressive_route.dart`
Spring slide-up route with rounding top corners (mini player to Now Playing).
```dart
import 'package:flutter/material.dart';

import 'expressive_motion.dart';

/// Route that rises from the bottom on a spring while its top corners round
/// off, for opening Now Playing from the mini player.
class ExpressiveRoute<T> extends PageRoute<T> {
  ExpressiveRoute({required this.builder});
  final WidgetBuilder builder;

  @override
  Duration get transitionDuration => ExpressiveMotion.spatialDefault.duration;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);
  @override
  bool get opaque => true;
  @override
  bool get barrierDismissible => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;

  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> b) =>
      builder(context);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: ExpressiveMotion.spatialDefault,
      reverseCurve: Curves.easeInCubic,
    );
    return AnimatedBuilder(
      animation: curved,
      builder: (context, _) {
        final v = curved.value;
        return FractionalTranslation(
          translation: Offset(0, 1 - v),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(32 * (1 - v.clamp(0.0, 1.0))),
            ),
            child: FadeTransition(
              opacity: CurvedAnimation(
                  parent: animation, curve: const Interval(0, 0.4)),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
```

### 1.4 `lib/ui/widgets/expressive_play_button.dart`
Play/pause: container morphs circle <-> 9-sided cookie, icon cross-fades, squashes to 0.9 on press with a spring.
```dart
import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';

/// Filled play/pause button whose container morphs circle <-> cookie and whose
/// icon cross-fades. Squashes slightly while pressed.
class ExpressivePlayButton extends StatefulWidget {
  const ExpressivePlayButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 88,
  });

  final bool playing;
  final VoidCallback onPressed;
  final double size;

  @override
  State<ExpressivePlayButton> createState() => _ExpressivePlayButtonState();
}

class _ExpressivePlayButtonState extends State<ExpressivePlayButton>
    with TickerProviderStateMixin {
  static final _morph =
      Morph(MaterialShapes.circle, MaterialShapes.cookie9Sided);

  late final AnimationController _shape = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.effectsSlow.duration,
    value: widget.playing ? 1 : 0,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: ExpressiveMotion.spatialFast.duration,
  );

  late final Animation<double> _shapeT =
      CurvedAnimation(parent: _shape, curve: ExpressiveMotion.effectsSlow);
  late final Animation<double> _scale = Tween<double>(begin: 1, end: 0.9)
      .animate(CurvedAnimation(
          parent: _press, curve: ExpressiveMotion.spatialFast));

  @override
  void didUpdateWidget(ExpressivePlayButton old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      widget.playing ? _shape.forward() : _shape.reverse();
    }
  }

  @override
  void dispose() {
    _shape.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: widget.playing ? 'Pause' : 'Play',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press.forward(),
        onTapUp: (_) => _press.reverse(),
        onTapCancel: () => _press.reverse(),
        onTap: widget.onPressed,
        child: ScaleTransition(
          scale: _scale,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: ClipPath(
              clipper: MorphClipper(_morph, _shapeT),
              child: ColoredBox(
                color: scheme.primary,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      widget.playing ? Icons.pause : Icons.play_arrow,
                      key: ValueKey(widget.playing),
                      size: widget.size * 0.45,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
```

### 1.5 `lib/ui/widgets/wavy_seek_bar.dart`
Wavy seek bar: wave animates (and amplitude fades to flat on pause), flat remaining track, pill thumb. Same value/max contract as `Slider`.
```dart
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Seek bar with a wavy played segment (wave animates while [playing]),
/// a flat remaining track and a pill thumb. Same contract as a Slider.
class WavySeekBar extends StatefulWidget {
  const WavySeekBar({
    super.key,
    required this.value,
    required this.max,
    required this.playing,
    this.onChanged,
    this.onChangeEnd,
  });

  final double value;
  final double max;
  final bool playing;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<WavySeekBar> createState() => _WavySeekBarState();
}

class _WavySeekBarState extends State<WavySeekBar>
    with TickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final AnimationController _amp = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
    value: widget.playing ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _phase.repeat();
  }

  @override
  void didUpdateWidget(WavySeekBar old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) {
      if (widget.playing) {
        _phase.repeat();
        _amp.forward();
      } else {
        _amp.reverse().whenComplete(() {
          if (mounted && !widget.playing) _phase.stop();
        });
      }
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _amp.dispose();
    super.dispose();
  }

  double _toValue(double dx, double width) =>
      (dx / width).clamp(0.0, 1.0) * widget.max;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onChanged != null;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return Semantics(
        slider: true,
        value: '${(widget.value / (widget.max == 0 ? 1 : widget.max) * 100).round()}%',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: enabled
              ? (d) {
                  final v = _toValue(d.localPosition.dx, w);
                  widget.onChanged!(v);
                  widget.onChangeEnd?.call(v);
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) => widget.onChanged!(_toValue(d.localPosition.dx, w))
              : null,
          onHorizontalDragEnd: enabled
              ? (_) => widget.onChangeEnd?.call(widget.value)
              : null,
          child: CustomPaint(
            size: Size(w, 48),
            painter: _WavyPainter(
              fraction: widget.max <= 0 ? 0 : widget.value / widget.max,
              phase: _phase,
              amp: _amp,
              active: scheme.primary,
              inactive: scheme.primary.withValues(alpha: 0.24),
              enabled: enabled,
            ),
          ),
        ),
      );
    });
  }
}

class _WavyPainter extends CustomPainter {
  _WavyPainter({
    required this.fraction,
    required this.phase,
    required this.amp,
    required this.active,
    required this.inactive,
    required this.enabled,
  }) : super(repaint: Listenable.merge([phase, amp]));

  final double fraction;
  final Animation<double> phase;
  final Animation<double> amp;
  final Color active, inactive;
  final bool enabled;

  static const double _stroke = 5, _wavelength = 36, _maxAmp = 4, _gap = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final thumbX = (size.width * fraction.clamp(0.0, 1.0))
        .clamp(_stroke, size.width - _stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;

    // Remaining track (flat).
    if (thumbX + _gap < size.width - _stroke) {
      canvas.drawLine(
        Offset(thumbX + _gap, cy),
        Offset(size.width - _stroke / 2, cy),
        paint..color = inactive,
      );
    }

    // Played segment (wavy).
    final a = _maxAmp * amp.value;
    final shift = phase.value * 2 * math.pi;
    final path = Path()..moveTo(_stroke / 2, cy + a * math.sin(-shift));
    for (double x = _stroke / 2; x <= thumbX - _gap; x += 2) {
      path.lineTo(
          x, cy + a * math.sin(x / _wavelength * 2 * math.pi - shift));
    }
    canvas.drawPath(path, paint..color = enabled ? active : inactive);

    // Pill thumb.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(thumbX, cy), width: 5, height: 28),
        const Radius.circular(3),
      ),
      Paint()..color = enabled ? active : inactive,
    );
  }

  @override
  bool shouldRepaint(_WavyPainter o) =>
      o.fraction != fraction ||
      o.active != active ||
      o.inactive != inactive ||
      o.enabled != enabled;
}
```

### 1.6 `lib/ui/widgets/expressive_loader.dart`
Morphing-shape loading indicator.
```dart
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../theme/expressive_shapes.dart';

/// Expressive loading indicator: a filled shape that keeps morphing through a
/// sequence of Material shapes while rotating. Replaces
/// CircularProgressIndicator for indeterminate waits.
class ExpressiveLoader extends StatefulWidget {
  const ExpressiveLoader({super.key, this.size = 48, this.color});
  final double size;
  final Color? color;

  @override
  State<ExpressiveLoader> createState() => _ExpressiveLoaderState();
}

class _ExpressiveLoaderState extends State<ExpressiveLoader>
    with SingleTickerProviderStateMixin {
  static final _shapes = [
    MaterialShapes.softBurst,
    MaterialShapes.cookie9Sided,
    MaterialShapes.pentagon,
    MaterialShapes.pill,
    MaterialShapes.sunny,
    MaterialShapes.cookie4Sided,
    MaterialShapes.oval,
  ];
  static final _morphs = [
    for (var i = 0; i < _shapes.length; i++)
      Morph(_shapes[i], _shapes[(i + 1) % _shapes.length]),
  ];
  static const _stepMs = 650;

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _stepMs * _morphs.length),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Loading',
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final pos = _c.value * _morphs.length;
            final i = pos.floor().clamp(0, _morphs.length - 1);
            final t = Curves.easeInOutCubic.transform(pos - i);
            return Transform.rotate(
              angle: _c.value * 2 * math.pi * 2,
              child: ClipPath(
                clipper: MorphClipper(_morphs[i], AlwaysStoppedAnimation(t)),
                child: ColoredBox(color: color),
              ),
            );
          },
        ),
      ),
    );
  }
}
```

## 2. Theme: replace `lib/ui/theme/app_theme.dart` entirely

Color: dynamic color stays untouched (app.dart conversion stays). Emphasis comes from using stronger roles: filled `primary` for the main action, `primaryContainer` for the mini player and hero containers, `secondaryContainer` for selected/nav indicator, `surfaceContainerLow/High` for list items and bars. When dynamic color is unavailable the fallback uses the `vibrant` scheme variant.
Typography: weights w700 to w800 on titles/headlines/display with slight negative tracking (no font bundling, see section 0).
Shapes: component themes use the `Corners` scale (cards and dialogs 28, sheets 32 top, buttons stadium 56 high, inputs 20 filled, search bar stadium, nav indicator stadium).
```dart
import 'package:flutter/material.dart';

import 'expressive_shapes.dart';

/// Material 3 Expressive theme built from a [ColorScheme] (dynamic or seeded).
class AppTheme {
  AppTheme._();

  static const Color seed = Color(0xFF6750A4);

  /// Fallback when the device has no dynamic color. `vibrant` is more
  /// saturated than the default tonal spot, which suits Expressive.
  static ColorScheme fallbackScheme(Brightness brightness) =>
      ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
      );

  static TextTheme _emphasize(TextTheme t) {
    TextStyle? w(TextStyle? s, FontWeight weight, [double? ls]) =>
        s?.copyWith(fontWeight: weight, letterSpacing: ls);
    return t.copyWith(
      displayLarge: w(t.displayLarge, FontWeight.w800, -1),
      displayMedium: w(t.displayMedium, FontWeight.w800, -0.5),
      displaySmall: w(t.displaySmall, FontWeight.w800, -0.5),
      headlineLarge: w(t.headlineLarge, FontWeight.w800, -0.25),
      headlineMedium: w(t.headlineMedium, FontWeight.w700),
      headlineSmall: w(t.headlineSmall, FontWeight.w700),
      titleLarge: w(t.titleLarge, FontWeight.w700),
      titleMedium: w(t.titleMedium, FontWeight.w700),
      titleSmall: w(t.titleSmall, FontWeight.w700),
      labelLarge: w(t.labelLarge, FontWeight.w700),
      labelMedium: w(t.labelMedium, FontWeight.w600),
    );
  }

  static ThemeData build(ColorScheme scheme) {
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    const stadium = StadiumBorder();
    return base.copyWith(
      textTheme: _emphasize(base.textTheme),
      scaffoldBackgroundColor: scheme.surface,
      navigationBarTheme: NavigationBarThemeData(
        height: 80,
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: stadium,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontSize: 12,
              fontWeight: s.contains(WidgetState.selected)
                  ? FontWeight.w800
                  : FontWeight.w600,
            )),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: base.textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w800, color: scheme.onSurface),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.lg)),
      ),
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.xl)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.xl)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 56),
          shape: stadium,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 56),
          shape: stadium,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: stadium,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.m)),
        labelStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        constraints: const BoxConstraints(minHeight: 56),
        shape: const WidgetStatePropertyAll(stadium),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.l)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
      ),
    );
  }
}
```
Then edit `lib/ui/app.dart` and `lib/main.dart` (only these lines): replace every `ColorScheme.fromSeed(seedColor: AppTheme.seed)` with `AppTheme.fallbackScheme(Brightness.light)` and every `ColorScheme.fromSeed(seedColor: AppTheme.seed, brightness: Brightness.dark)` with `AppTheme.fallbackScheme(Brightness.dark)`. In `main.dart` the error-app `theme:`/`darkTheme:` lines are the same pattern. Do not touch anything else in those files (other workers edit them; make a minimal diff).

## 3. Cover art: `lib/ui/widgets/cover_art.dart`

Add one optional param `final RoundedPolygon? shape;` (import `package:material_new_shapes/material_new_shapes.dart` and `../theme/expressive_shapes.dart`). At the end of `build`, replace the final `return ClipRRect(...)` with:
```dart
    if (shape != null) {
      return ClipPath(clipper: PolygonClipper(shape!), child: box);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: box);
```
Default `radius` changes from 8 to 16. Callers:
- Track rows (`track_tile.dart`): `CoverArt(path:..., size: 52, radius: 16)`.
- Mini player: `shape: MaterialShapes.circle`, size 48.
- Now Playing: `shape: MaterialShapes.cookie9Sided` (see section 5). Placeholder icon keeps working because the clip is applied outside.
- Group tiles (`group_tile.dart`): leave but set radius to 20 for `GroupCard`, 16 for list tile.

## 4. Mini player: rewrite `lib/ui/widgets/mini_player.dart` build body

Floating rounded card instead of a full-width bar. Keep imports, class, providers, null check. Replace everything from `return Material(` to the end of `build` with:
```dart
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: scheme.primaryContainer,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.xl)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openNowPlaying(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: Row(
                  children: [
                    Hero(
                      tag: 'cover-${track.id}',
                      child: CoverArt(
                          path: track.coverPath,
                          size: 48,
                          shape: MaterialShapes.circle),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                  color: scheme.onPrimaryContainer)),
                          Text(track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onPrimaryContainer
                                      .withValues(alpha: 0.75))),
                        ],
                      ),
                    ),
                    if (state.buffering)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: ExpressiveLoader(size: 32),
                      )
                    else
                      ExpressivePlayButton(
                        size: 48,
                        playing: state.playing,
                        onPressed: () => player.togglePlay(),
                      ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Next',
                      color: scheme.onPrimaryContainer,
                      icon: const Icon(Icons.skip_next_rounded),
                      onPressed: () => player.next(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  backgroundColor:
                      scheme.onPrimaryContainer.withValues(alpha: 0.15),
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
```
Add imports: `package:material_new_shapes/material_new_shapes.dart`, `../theme/expressive_shapes.dart`, `expressive_loader.dart`, `expressive_play_button.dart`. The mini cover Hero tag matches Now Playing's existing `cover-${track.id}` Hero; section 5 supplies the morphing flight.

## 5. Now Playing: `lib/ui/screens/now_playing_screen.dart`

Priority screen. Edits in order:

1. `openNowPlaying`: use `Navigator.of(context).push(ExpressiveRoute<void>(builder: (_) => const NowPlayingScreen()));` (import `../theme/expressive_route.dart`).
2. App bar: `AppBar(title: const Text('Now playing'), centerTitle: true, backgroundColor: Colors.transparent, actions: [IconButton.filledTonal(tooltip:'Queue', icon: const Icon(Icons.queue_music_rounded), onPressed: ...), const SizedBox(width: 8)])`. Leading: keep default back (add `leading: IconButton.filledTonal(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => Navigator.of(context).maybePop())`).
3. Cover: replace the `Hero(...)` subtree with the following (cookie mask, morphs from the mini player's circle during the Hero flight, gently rotates while playing is NOT used to keep it cheap):
```dart
Hero(
  tag: 'cover-${track.id}',
  flightShuttleBuilder: (ctx, anim, dir, from, to) {
    final t = CurvedAnimation(
        parent: dir == HeroFlightDirection.push ? anim : ReverseAnimation(anim),
        curve: ExpressiveMotion.effectsDefault);
    return ClipPath(
      clipper: MorphClipper(
          Morph(MaterialShapes.circle, MaterialShapes.cookie9Sided), t),
      child: to.widget is Hero
          ? (to.widget as Hero).child
          : const SizedBox.shrink(),
    );
  },
  child: CoverArt(
    path: track.coverPath,
    shape: MaterialShapes.cookie9Sided,
    icon: Icons.music_note,
  ),
),
```
   Remove the `Material(color: transparent)` wrapper and the `radius: 28`. Keep the `AspectRatio(aspectRatio: 1)` and `Center`. Add padding `EdgeInsets.all(8)` around it so the cookie bumps are not clipped by the screen edge. Add imports (`material_new_shapes`, `expressive_shapes.dart`, `expressive_motion.dart`).
   (If Hero flight with `to.widget` casting causes analyzer trouble, fall back to plain `Hero` with default flight; do not spend time.)
4. Title block (`_TrackInfo`): title style `theme.textTheme.headlineMedium` (w700 from theme) maxLines 2; artist line `titleMedium` color `primary`; favorite button becomes `IconButton.filledTonal` size 28 with `Icons.favorite_rounded / favorite_border_rounded`, `isSelected` color `scheme.onErrorContainer` on `errorContainer` when favorite (use `style: IconButton.styleFrom(backgroundColor: favorite ? scheme.errorContainer : null, foregroundColor: favorite ? scheme.onErrorContainer : null)`).
5. Seek bar: replace the `Slider(...)` with
```dart
WavySeekBar(
  value: position,
  max: max,
  playing: state.playing && !state.buffering,
  onChanged: total > 0 ? (v) => setState(() => _dragMs = v) : null,
  onChangeEnd: total > 0
      ? (v) {
          setState(() => _dragMs = null);
          player.seek(Duration(milliseconds: v.round()));
        }
      : null,
),
```
   Time labels row below stays; style them `theme.textTheme.labelMedium` with `onSurfaceVariant`.
6. Transport: replace the whole `Row(... spaceEvenly ...)` containing shuffle/prev/play/next/repeat with a two-part layout:
```dart
Row(
  mainAxisAlignment: MainAxisAlignment.center,
  children: [
    _ModeButton(... shuffle, unchanged args ...),
    const SizedBox(width: 8),
    // connected button group: prev | play | next, 4 dp apart
    _TransportButton(
      tooltip: 'Previous',
      icon: Icons.skip_previous_rounded,
      onPressed: () => player.previous(),
      radius: const BorderRadius.horizontal(
          left: Radius.circular(40), right: Radius.circular(12)),
    ),
    const SizedBox(width: 4),
    state.buffering
        ? const SizedBox(width: 88, height: 88, child: Center(child: ExpressiveLoader(size: 56)))
        : ExpressivePlayButton(
            size: 88,
            playing: state.playing,
            onPressed: () => player.togglePlay(),
          ),
    const SizedBox(width: 4),
    _TransportButton(
      tooltip: 'Next',
      icon: Icons.skip_next_rounded,
      onPressed: () => player.next(),
      radius: const BorderRadius.horizontal(
          left: Radius.circular(12), right: Radius.circular(40)),
    ),
    const SizedBox(width: 8),
    _ModeButton(... repeat, unchanged args ...),
  ],
),
```
   Add this widget (replaces `_PlayButton`, which must be deleted):
```dart
class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    required this.radius,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 64,
      height: 72,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: scheme.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, size: 32, color: scheme.onSecondaryContainer),
          ),
        ),
      ),
    );
  }
}
```
   Width budget: shuffle 48 + 8 + 64 + 4 + 88 + 4 + 64 + 8 + 48 = 336 dp, fits 360 dp minus 48 padding = 312? It does NOT. Therefore: change screen horizontal padding to 16 (from 24) and make `_TransportButton` width 56 and `_ModeButton` use `iconSize: 24` with default 48 box: total 48+8+56+4+88+4+56+8+48 = 320 <= 328 available (360-32). Use these numbers (width: 56).
7. `_ModeButton`: keep, but active uses `IconButton.filled` with `style: IconButton.styleFrom(shape: const StadiumBorder())`-equivalent default circle is fine; use rounded icons (`shuffle_rounded`, `repeat_rounded`, `repeat_one_rounded`).
8. Footer "Up next" becomes a tonal pill button: `FilledButton.tonalIcon(onPressed: () => showQueueSheet(context), icon: const Icon(Icons.queue_music_rounded), label: Text('Up next - ${state.queue.length}'))` (use the real middle dot character already in the file).
9. Background: wrap `Scaffold` body in `DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [theme.colorScheme.primaryContainer.withValues(alpha: 0.55), theme.colorScheme.surface])))`; scaffold `backgroundColor: Colors.transparent` is NOT needed, keep the scaffold color and put the DecoratedBox inside `body`.

## 6. Home: `lib/ui/screens/home_screen.dart`

Do NOT use NestedScrollView / SliverAppBar (the tabs live in an IndexedStack, every offstage tab would fight over the primary scroll controller and crash). Instead, a large static header:

- Replace `appBar: AppBar(...)` with `appBar: null` and put at the top of the body `Column` (before the search padding):
```dart
Padding(
  padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
  child: Row(
    children: [
      Expanded(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Align(
            key: ValueKey(_index),
            alignment: Alignment.centerLeft,
            child: Text(
              _titles[_index],
              style: Theme.of(context).textTheme.displaySmall,
            ),
          ),
        ),
      ),
      IconButton.filledTonal(
        tooltip: 'Settings',
        icon: const Icon(Icons.settings_rounded),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
        ),
      ),
    ],
  ),
),
```
  Wrap the whole body Column in `SafeArea(top: true, ...)` (change `top: false` to default since the app bar is gone).
- Search bar: remove the `barElevation` line (theme provides it); add `barLeading: const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.search_rounded))`. Padding around: `EdgeInsets.fromLTRB(16, 4, 16, 8)`.
- Bottom area: the `NavigationBar` already gets stadium indicator + bold labels from the theme. Use rounded icon variants (`Icons.music_note_rounded` etc. selected, `*_outlined` unselected is fine to leave). Keep `Column(MiniPlayer, NavigationBar)`; the mini player is now a floating card with 12 side margin.
- Tab switch motion: replace `IndexedStack(...)` NOT (keeps state); wrap it as `AnimatedSwitcher` no. Leave as is.

Songs toolbar: `lib/ui/screens/songs_tab.dart` `_Toolbar`: replace the Row with a floating toolbar pill:
```dart
Padding(
  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
  child: Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    shape: const StadiumBorder(),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [ /* the two existing FilterChips, but with
                 `shape: const StadiumBorder()`, `side: BorderSide.none`,
                 and an 8 dp SizedBox between */ ]),
            ),
          ),
          /* existing PopupMenuButton (icon: Icons.sort_rounded) */
          /* existing direction IconButton wrapped as IconButton.filledTonal */
        ],
      ),
    ),
  ),
),
```
Keep all callbacks identical.

## 7. Lists (rounded, segmented)

- `track_tile.dart`: wrap the existing `ListTile` so each row is its own rounded container:
```dart
Padding(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
  child: Material(
    color: isCurrent ? theme.colorScheme.secondaryContainer : theme.colorScheme.surfaceContainerLow,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.lg)),
    clipBehavior: Clip.antiAlias,
    child: ListTile( ...existing args..., selected: false /* color comes from Material */, ),
  ),
)
```
  Keep the existing `onTap`/`onLongPress` on the ListTile. Replace the downloading `CircularProgressIndicator(...)` (20x20) with the same indicator but `strokeCap: StrokeCap.round` kept (determinate progress is fine; use `ExpressiveLoader(size: 20)` only when `download!.total == 0`). Cover size 52, radius 16.
- Settings (`settings_screen.dart`): group the four `ListTile`s into one segmented section: put them in a `Padding(horizontal 16)` + `Column` where tile i is wrapped in `Material(color: surfaceContainerLow, shape: RoundedRectangleBorder(borderRadius: groupedRadius(i, 4)))` separated by `SizedBox(height: 2)`. Do not alter onTap handlers.
- `async_body.dart` and `splash_screen.dart` and other full-screen waits: replace `CircularProgressIndicator()` (no value, no strokeWidth small-inline) with `ExpressiveLoader(size: 56)`. Leave tiny inline 20 to 22 dp spinners that sit inside buttons as they are.
- `sync_banner.dart`: `LinearProgressIndicator` gets `minHeight: 6, borderRadius: BorderRadius.circular(3)` and horizontal padding 16.

## 8. Motion summary (all tokens already in `ExpressiveMotion`)

| Interaction | Curve | Duration |
|---|---|---|
| Now Playing open/close | `spatialDefault` in / `easeInCubic` out | curve.duration (~460 ms) in, 260 ms out |
| Hero cover morph circle to cookie | `effectsDefault` | route duration |
| Play/pause container morph | `effectsSlow` | curve.duration |
| Play button press squash | `spatialFast` | curve.duration (~330 ms) |
| Icon cross-fade | linear | 180 ms |
| Wave amplitude on pause/play | linear | 400 ms |
| Home title change | default fade | 250 ms |
Do not add other animations.

## 9. Login (visual only, after the login worker finishes)

Touch only decoration, never controllers/validators/handlers:
- Hero at top of the form column: a 144 dp `ClipPath(clipper: PolygonClipper(MaterialShapes.softBurst), child: ColoredBox(color: scheme.primaryContainer, child: Icon(Icons.music_note_rounded, size: 64, color: scheme.onPrimaryContainer)))` centered, 24 dp above the title.
- Title uses `textTheme.displaySmall` (w800), subtitle `bodyLarge` in `onSurfaceVariant`.
- Fields: nothing to do per field; the global `inputDecorationTheme` (filled, radius 20, no outline) styles them. Remove any `border: OutlineInputBorder()` overrides if present.
- Primary submit button: `FilledButton` is already 56 dp stadium via theme; make it full width.
- The `Card.filled` containers already take radius 28 from `cardTheme`.
- Replace the in-page `LinearProgressIndicator()` with `ExpressiveLoader(size: 40)` centered.

## 10. Order of work and acceptance

1. pubspec + pub get. 2. Section 1 files. 3. Section 2 theme + app.dart/main.dart fallback lines. 4. cover_art. 5. mini_player. 6. now_playing. 7. home + songs toolbar. 8. lists. 9. login visuals. After each: `flutter analyze` clean.
Acceptance: `flutter analyze` has no errors or warnings; app builds; Now Playing shows a cookie-shaped cover, wavy seek bar that goes flat when paused, 88 dp play button that morphs circle/cookie on state change, prev/next flanking it with asymmetric corners; mini player is a floating primaryContainer card with circle cover; home has a large bold title, rounded search bar, pill filter toolbar, rounded track rows. Touch targets stay >= 48 dp. All existing tooltips / semantics labels stay.
