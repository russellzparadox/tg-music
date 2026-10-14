import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// A horizontal drag above this fraction of the width skips the track...
const double _skipCommitFraction = 0.3;

/// ...or a fling faster than this (logical px per second) skips it.
const double _flingVelocity = 600;

/// Upward drag distance that triggers [TrackSwipe.onSwipeUp].
const double _swipeUpDistance = 48;

/// Horizontal distance at which the content has faded to its minimum opacity.
const double _fadeDistance = 320;
const double _minFadeOpacity = 0.6;

/// Wraps [child] so that a horizontal drag moves it with the finger and, on
/// release, either skips the track (left = [onNext], right = [onPrevious]) or
/// springs back. An upward swipe calls [onSwipeUp].
///
/// Taps and nested buttons inside [child] keep working: the drag recognizers
/// only win once the pointer moves past the touch slop.
class TrackSwipe extends StatefulWidget {
  const TrackSwipe({
    super.key,
    required this.child,
    this.onNext,
    this.onPrevious,
    this.onSwipeUp,
    this.onDragProgress,
    this.onDragEnd,
  });

  final Widget child;

  /// Called after a left swipe has slid the content out.
  final Future<void> Function()? onNext;

  /// Called after a right swipe has slid the content out.
  final Future<void> Function()? onPrevious;

  /// Called on an upward swipe.
  final VoidCallback? onSwipeUp;

  /// Horizontal drag position normalized to -1..1 (by width). Called on every
  /// drag update, and with 0 when the content settles back.
  final ValueChanged<double>? onDragProgress;

  /// Called when the finger lifts after a horizontal drag, before the content
  /// settles or skips.
  final VoidCallback? onDragEnd;

  @override
  State<TrackSwipe> createState() => _TrackSwipeState();
}

class _TrackSwipeState extends State<TrackSwipe>
    with SingleTickerProviderStateMixin {
  /// Horizontal offset in px. Follows the finger and drives the animations.
  late final AnimationController _offset = AnimationController.unbounded(
    vsync: this,
  )..addListener(_onOffsetChanged);

  double _verticalDrag = 0;
  bool _busy = false;

  @override
  void dispose() {
    // Recenter the stereo pan if the widget goes away mid-drag.
    widget.onDragProgress?.call(0);
    _offset.dispose();
    super.dispose();
  }

  double get _width => context.size?.width ?? 0;

  void _onOffsetChanged() {
    final width = _width;
    if (width > 0) widget.onDragProgress?.call(_offset.value / width);
  }

  void _onHorizontalDragStart(DragStartDetails _) {
    if (_busy) return;
    _offset.stop();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (_busy) return;
    _offset.value += details.delta.dx;
  }

  void _onHorizontalDragCancel() {
    if (_busy) return;
    widget.onDragEnd?.call();
    _springBack(0);
  }

  Future<void> _onHorizontalDragEnd(DragEndDetails details) async {
    if (_busy) return;
    widget.onDragEnd?.call();
    final width = _width;
    final vx = details.primaryVelocity ?? 0;
    final dx = _offset.value;
    final fling = vx.abs() > _flingVelocity;
    final far = width > 0 && dx.abs() > width * _skipCommitFraction;

    if (!fling && !far) {
      _springBack(vx);
      return;
    }

    // A fling decides by its own direction; a slow long drag by where the
    // content was dragged. Left = next, right = previous.
    final forward = fling ? vx < 0 : dx < 0;
    final callback = forward ? widget.onNext : widget.onPrevious;
    final target = forward ? -width : width;

    _busy = true;
    try {
      HapticFeedback.selectionClick();
      await _offset.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeIn,
      );
      if (!mounted) {
        widget.onDragProgress?.call(0);
        return;
      }

      await callback?.call();
      if (!mounted) {
        widget.onDragProgress?.call(0);
        return;
      }

      // Bring the new track in from the opposite side.
      _offset.value = -target;
      await _offset.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } finally {
      _busy = false;
    }
  }

  void _springBack(double velocity) {
    _offset.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: 420,
          ratio: 0.75,
        ),
        _offset.value,
        0,
        velocity,
      ),
    );
  }

  void _onVerticalDragStart(DragStartDetails _) => _verticalDrag = 0;

  void _onVerticalDragUpdate(DragUpdateDetails details) =>
      _verticalDrag += details.delta.dy;

  void _onVerticalDragEnd(DragEndDetails details) {
    final vy = details.primaryVelocity ?? 0;
    final up = _verticalDrag < -_swipeUpDistance || vy < -_flingVelocity;
    _verticalDrag = 0;
    if (up) widget.onSwipeUp?.call();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onHorizontalDragCancel: _onHorizontalDragCancel,
      onVerticalDragStart: widget.onSwipeUp == null
          ? null
          : _onVerticalDragStart,
      onVerticalDragUpdate: widget.onSwipeUp == null
          ? null
          : _onVerticalDragUpdate,
      onVerticalDragEnd: widget.onSwipeUp == null ? null : _onVerticalDragEnd,
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) {
          final dx = _offset.value;
          final opacity = (1 - (dx.abs() / _fadeDistance) * 0.4)
              .clamp(_minFadeOpacity, 1.0)
              .toDouble();
          return Opacity(
            opacity: opacity,
            child: Transform.translate(offset: Offset(dx, 0), child: child),
          );
        },
      ),
    );
  }
}
