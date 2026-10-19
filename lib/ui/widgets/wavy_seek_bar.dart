import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import 'player/on_art.dart';

/// Seek bar with a wavy played segment (wave animates while [playing]),
/// a flat remaining track and a pill thumb. Same contract as a Slider.
///
/// In the Apple Music style it is a thin capsule without a thumb instead, in
/// white over the player background; it grows taller while dragged.
class WavySeekBar extends StatefulWidget {
  const WavySeekBar({
    super.key,
    required this.value,
    required this.max,
    required this.playing,
    this.onChanged,
    this.onChangeEnd,
    this.semanticValue,
    this.semanticIncreasedValue,
    this.semanticDecreasedValue,
    this.onIncrease,
    this.onDecrease,
    this.onDraggingChanged,
    this.energy,
  });

  /// Phrase energy 0..1 of the song (beat effect): the wave's amplitude follows
  /// it. Null keeps the full amplitude.
  final double? energy;

  final double value;
  final double max;
  final bool playing;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String? semanticValue;

  /// Spoken value after an increase or decrease step. Semantics requires both
  /// values whenever the matching action is set; they fall back to the current
  /// value when not given.
  final String? semanticIncreasedValue;
  final String? semanticDecreasedValue;
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;

  /// Apple capsule only: called when a touch starts / ends on the bar.
  final ValueChanged<bool>? onDraggingChanged;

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

  // Null until the first didChangeDependencies, so the initial sync always runs
  // (the spec's plain bool would skip it when reduce motion is off and playing).
  bool? _reduce;

  /// The Apple capsule has no wave, so nothing animates.
  bool _apple = false;
  bool get _animate => widget.playing && _reduce != true && !_apple;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = reduceMotion(context);
    final apple = context.isApple;
    if (r != _reduce || apple != _apple) {
      _reduce = r;
      _apple = apple;
      _sync();
    }
  }

  @override
  void didUpdateWidget(WavySeekBar old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) _sync();
  }

  void _sync() {
    if (_animate) {
      _phase.repeat();
      _amp.forward();
    } else if (_reduce == true) {
      _phase.stop();
      _amp.value = 0; // flat line, no animation
    } else {
      _amp.reverse().whenComplete(() {
        if (mounted && !_animate) _phase.stop();
      });
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _amp.dispose();
    super.dispose();
  }

  bool _dragging = false;

  void _setDragging(bool v) {
    if (_dragging == v) return;
    setState(() => _dragging = v);
    widget.onDraggingChanged?.call(v);
  }

  static final SpringCurve _grow = SpringCurve(stiffness: 380, damping: 0.8);

  /// Apple style: 4 dp capsule (white 25 % track, 70 % fill, no thumb) that
  /// grows to 10 dp while dragging.
  Widget _buildCapsule() {
    final enabled = widget.onChanged != null;
    final fraction = widget.max <= 0
        ? 0.0
        : (widget.value / widget.max).clamp(0.0, 1.0);
    final valueText = widget.semanticValue ?? '${(fraction * 100).round()}%';
    final height = _dragging ? 10.0 : 4.0;
    // Grows and settles with an iOS-like spring (slight overshoot).
    final duration = reduceMotion(context) ? Duration.zero : _grow.duration;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return Semantics(
          slider: true,
          label: 'Seek',
          value: valueText,
          increasedValue: widget.onIncrease == null
              ? null
              : widget.semanticIncreasedValue ?? valueText,
          decreasedValue: widget.onDecrease == null
              ? null
              : widget.semanticDecreasedValue ?? valueText,
          onIncrease: widget.onIncrease,
          onDecrease: widget.onDecrease,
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
                ? (_) {
                    widget.onChangeEnd?.call(widget.value);
                  }
                : null,
            // The bar grows the moment a finger lands (a tap's down callback
            // would wait for the press timeout).
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: enabled ? (_) => _setDragging(true) : null,
              onPointerUp: (_) => _setDragging(false),
              onPointerCancel: (_) => _setDragging(false),
              child: SizedBox(
                height: 32,
                child: Align(
                  alignment: Alignment.center,
                  child: AnimatedContainer(
                    key: const ValueKey('capsule-track'),
                    duration: duration,
                    curve: _grow,
                    height: height,
                    decoration: BoxDecoration(
                      color: OnArt.track,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FractionallySizedBox(
                          widthFactor: fraction,
                          heightFactor: 1,
                          child: const ColoredBox(color: OnArt.bar),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  double _toValue(double dx, double width) =>
      (dx / width).clamp(0.0, 1.0) * widget.max;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onChanged != null;
    if (_apple) return _buildCapsule();
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final valueText =
            widget.semanticValue ??
            '${(widget.value / (widget.max == 0 ? 1 : widget.max) * 100).round()}%';
        return Semantics(
          slider: true,
          label: 'Seek',
          value: valueText,
          increasedValue: widget.onIncrease == null
              ? null
              : widget.semanticIncreasedValue ?? valueText,
          decreasedValue: widget.onDecrease == null
              ? null
              : widget.semanticDecreasedValue ?? valueText,
          onIncrease: widget.onIncrease,
          onDecrease: widget.onDecrease,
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
                energy: widget.energy,
                active: scheme.primary,
                inactive: scheme.primary.withValues(alpha: 0.32),
                enabled: enabled,
              ),
            ),
          ),
        );
      },
    );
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
    this.energy,
  }) : super(repaint: Listenable.merge([phase, amp]));

  final double fraction;
  final Animation<double> phase;
  final Animation<double> amp;
  final Color active, inactive;
  final bool enabled;
  final double? energy;

  static const double _stroke = 5, _wavelength = 36, _maxAmp = 4, _gap = 8;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final thumbX = (size.width * fraction.clamp(0.0, 1.0)).clamp(
      _stroke,
      size.width - _stroke,
    );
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
    // Quiet passages ripple less: 30 % amplitude at zero energy, full at one.
    final energyScale = energy == null
        ? 1.0
        : 0.3 + 0.7 * energy!.clamp(0.0, 1.0);
    final a = _maxAmp * amp.value * energyScale;
    final shift = phase.value * 2 * math.pi;
    final path = Path()..moveTo(_stroke / 2, cy + a * math.sin(-shift));
    for (double x = _stroke / 2; x <= thumbX - _gap; x += 2) {
      path.lineTo(x, cy + a * math.sin(x / _wavelength * 2 * math.pi - shift));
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
      o.enabled != enabled ||
      o.energy != energy;
}
