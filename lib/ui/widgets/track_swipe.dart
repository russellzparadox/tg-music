import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/expressive_motion.dart' show reduceMotion;

/// A horizontal drag above this fraction of the width skips the track...
const double _skipCommitFraction = 0.3;

/// ...or a fling faster than this (logical px per second) skips it.
const double _flingVelocity = 600;

/// Upward drag distance that triggers [TrackSwipe.onSwipeUp].
const double _swipeUpDistance = 48;

/// Gap between the content and a neighbour sliding in beside it.
const double _neighborGap = 12;

/// Share of the finger movement that gets through where there is no neighbour
/// (first track going back, last track going forward).
const double _rubberBand = 0.3;

/// Wraps [child] so that a horizontal drag moves it with the finger and, on
/// release, either skips the track (left = [onNext], right = [onPrevious]) or
/// springs back. An upward swipe calls [onSwipeUp].
///
/// Like a pager, the neighbouring track ([nextPreview] to the right of the
/// content, [previousPreview] to its left) slides in as the content slides
/// out, both visible at once. A null preview means there is no such track:
/// dragging that way meets resistance and never skips.
///
/// Taps and nested buttons inside [child] keep working: the drag recognizers
/// only win once the pointer moves past the touch slop.
class TrackSwipe extends StatefulWidget {
  const TrackSwipe({
    super.key,
    this.child,
    this.pinnedBuilder,
    this.springRelease = false,
    this.onNext,
    this.onPrevious,
    this.onSwipeUp,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    this.onDragProgress,
    this.onDragEnd,
    this.nextPreview,
    this.previousPreview,
    this.contentKey,
    this.onSwipeCommit,
    this.onSettled,
  });

  /// What moves with the finger (the whole swipe area).
  final Widget? child;

  /// Alternative to [child]: the host builds a stationary frame (e.g. a glass
  /// pill) and places the moving content in it with the `stage` function it
  /// is given. Only the staged content follows the finger and the previews
  /// peek in from the stage's edges (clipped to it); the frame never moves.
  /// Gestures still cover the whole frame.
  final Widget Function(
    BuildContext context,
    Widget Function(Widget content) stage,
  )?
  pinnedBuilder;

  /// Release slides the content out on a spring that continues the finger's
  /// velocity (iOS feel) instead of a fixed ease-in.
  final bool springRelease;

  /// Called after a left swipe has slid the content out.
  final Future<void> Function()? onNext;

  /// Called after a right swipe has slid the content out.
  final Future<void> Function()? onPrevious;

  /// Called on an upward swipe.
  final VoidCallback? onSwipeUp;

  /// Interactive vertical drag. When any of these four is set it replaces
  /// [onSwipeUp]: the host gets the whole gesture instead of a threshold.
  /// [onVerticalDragUpdate] receives the cumulative vertical distance since
  /// the drag started (negative = up); [onVerticalDragEnd] the release
  /// velocity in px/s (negative = up).
  final VoidCallback? onVerticalDragStart;
  final ValueChanged<double>? onVerticalDragUpdate;
  final ValueChanged<double>? onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;

  /// Horizontal drag position normalized to -1..1 (by width). Called on every
  /// drag update, and with 0 when the content settles back.
  final ValueChanged<double>? onDragProgress;

  /// Called when the finger lifts after a horizontal drag, before the content
  /// settles or skips.
  final VoidCallback? onDragEnd;

  /// What a left swipe brings in (the next track) and what a right swipe
  /// brings in (the previous one), sized like [child]. Null = no such track.
  final Widget? nextPreview;
  final Widget? previousPreview;

  /// Identifies what [child] shows (the track id). When it changes while a
  /// skip is in flight, the neighbour that slid in has become the content, so
  /// the offset resets to 0 at once with no flash.
  final Object? contentKey;

  /// Called when the finger lifts on a skip, before the slide-out starts.
  /// `true` = next.
  final ValueChanged<bool>? onSwipeCommit;

  /// Called once a gesture is completely over: after a skip's callback has
  /// finished, after a spring-back has settled, or on dispose.
  final VoidCallback? onSettled;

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

  /// Set while a skip waits for the host to swap in the new content.
  Completer<void>? _awaitingContent;

  bool get _hasNext => widget.nextPreview != null;
  bool get _hasPrevious => widget.previousPreview != null;

  /// Right-to-left: the pager is mirrored, so a swipe towards the right
  /// brings the next track in.
  bool _rtl = false;

  /// Sign of the offset that brings the next track in.
  double get _nextSide => _rtl ? 1 : -1;

  @override
  void didUpdateWidget(TrackSwipe old) {
    super.didUpdateWidget(old);
    final waiting = _awaitingContent;
    if (waiting != null &&
        !waiting.isCompleted &&
        widget.contentKey != old.contentKey) {
      // The neighbour that slid in is now the content: reset without a flash.
      _offset.stop();
      _offset.value = 0;
      waiting.complete();
    }
  }

  @override
  void dispose() {
    // Recenter the stereo pan and restore the volume if the widget goes away
    // mid-drag.
    widget.onDragProgress?.call(0);
    if (!_busy) widget.onSettled?.call();
    _offset.dispose();
    super.dispose();
  }

  /// Width of the swipe area, from the last layout.
  double _width = 0;

  void _onOffsetChanged() {
    final width = _width;
    if (width > 0) widget.onDragProgress?.call(_offset.value / width);
  }

  /// Where the pointer went down, to keep swipes that begin in the system's
  /// back-gesture strips (screen edges) out of the page.
  double? _downX;
  bool _edgeDrag = false;

  bool _startsInSystemEdge() {
    final x = _downX;
    if (x == null) return false;
    final mq = MediaQuery.of(context);
    return x < mq.systemGestureInsets.left ||
        x > mq.size.width - mq.systemGestureInsets.right;
  }

  void _onHorizontalDragStart(DragStartDetails _) {
    _edgeDrag = _startsInSystemEdge();
    if (_busy || _edgeDrag) return;
    _offset.stop();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (_busy || _edgeDrag) return;
    final delta = details.delta.dx;
    final from = _offset.value;
    final to = from + delta;
    final blocked = to * _nextSide > 0 ? !_hasNext : (to != 0 && !_hasPrevious);
    // Resistance only while pulling away from the centre on a blocked side.
    _offset.value = blocked && to.abs() > from.abs()
        ? from + delta * _rubberBand
        : to;
  }

  void _onHorizontalDragCancel() {
    if (_busy || _edgeDrag) return;
    widget.onDragEnd?.call();
    _springBack(0);
  }

  /// Spring-back, then tell the host the gesture is over.
  void _springBack(double velocity) {
    _offset
        .animateWith(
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
        )
        .whenComplete(() {
          if (!mounted || _busy) return;
          _offset.value = 0; // exactly at rest, whatever the spring left
          widget.onSettled?.call();
        });
  }

  Future<void> _onHorizontalDragEnd(DragEndDetails details) async {
    if (_busy || _edgeDrag) return;
    widget.onDragEnd?.call();
    final width = _width;
    final vx = details.primaryVelocity ?? 0;
    final dx = _offset.value;
    final fling = vx.abs() > _flingVelocity;
    final far = width > 0 && dx.abs() > width * _skipCommitFraction;
    // Reversing the drag only cancels: a flick back against where the page
    // was dragged never skips the other way.
    if (fling && dx.abs() > kTouchSlop && vx * dx < 0) {
      _springBack(vx);
      return;
    }

    if (!fling && !far) {
      _springBack(vx);
      return;
    }

    // A fling decides by its own direction; a slow long drag by where the
    // content was dragged. Left = next, right = previous.
    final forward = (fling ? vx : dx) * _nextSide > 0;
    final callback = forward ? widget.onNext : widget.onPrevious;
    final target = (forward ? _nextSide : -_nextSide) * width;
    if (forward ? !_hasNext : !_hasPrevious) {
      // No neighbour that way: nothing to skip to.
      _springBack(vx);
      return;
    }

    _busy = true;
    try {
      HapticFeedback.selectionClick();
      widget.onSwipeCommit?.call(forward);
      if (widget.springRelease && !reduceMotion(context)) {
        // Continue the finger's velocity (only towards the target, so it
        // never starts by moving away) and land on the neighbour.
        final v = vx * target > 0 ? vx : 0.0;
        await _offset.animateWith(
          SpringSimulation(
            SpringDescription.withDampingRatio(
              mass: 1,
              stiffness: 520,
              ratio: 1,
            ),
            _offset.value,
            target,
            v,
          ),
        );
        _offset.value = target;
      } else {
        await _offset.animateTo(
          target,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeIn,
        );
      }
      if (!mounted) {
        widget.onDragProgress?.call(0);
        widget.onSettled?.call();
        return;
      }

      // The neighbour is already in place, so the new track needs no slide-in:
      // as soon as the host swaps the content the offset snaps to 0. If the
      // skip does not change the content (e.g. "previous" restarting the
      // track), the content slides back instead.
      final changed = _awaitingContent = Completer<void>();
      final done = Future<void>.sync(() => callback?.call())
          .catchError((Object _) {});
      unawaited(done.whenComplete(() => widget.onSettled?.call()));
      await Future.any<void>([changed.future, done]);
      if (!mounted) {
        _awaitingContent = null;
        widget.onDragProgress?.call(0);
        return;
      }
      // The host's new content may land a frame or two after the callback
      // finished (the snapshot goes through a stream and a provider).
      for (var i = 0; i < 2 && !changed.isCompleted; i++) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      }
      _awaitingContent = null;
      if (!changed.isCompleted && _offset.value != 0) {
        await _offset.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      _awaitingContent = null;
      _busy = false;
    }
  }

  bool get _interactiveVertical =>
      widget.onVerticalDragStart != null ||
      widget.onVerticalDragUpdate != null ||
      widget.onVerticalDragEnd != null ||
      widget.onVerticalDragCancel != null;

  /// Direction the vertical drag committed to at touch slop (-1 up, 1 down),
  /// held until release so a down-then-up drag never counts as a swipe up.
  int _verticalLock = 0;

  void _onVerticalDragStart(DragStartDetails _) {
    _verticalDrag = 0;
    _verticalLock = 0;
    widget.onVerticalDragStart?.call();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _verticalDrag += details.delta.dy;
    if (_verticalLock == 0 && details.delta.dy != 0) {
      _verticalLock = details.delta.dy > 0 ? 1 : -1;
    }
    widget.onVerticalDragUpdate?.call(_verticalDrag);
  }

  void _onVerticalDragCancel() {
    _verticalDrag = 0;
    widget.onVerticalDragCancel?.call();
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_interactiveVertical) {
      _verticalDrag = 0;
      widget.onVerticalDragEnd?.call(details.primaryVelocity ?? 0);
      return;
    }
    final vy = details.primaryVelocity ?? 0;
    final up =
        _verticalLock < 0 &&
        (_verticalDrag < -_swipeUpDistance || vy < -_flingVelocity);
    _verticalDrag = 0;
    _verticalLock = 0;
    if (up) widget.onSwipeUp?.call();
  }

  @override
  Widget build(BuildContext context) {
    _rtl = Directionality.of(context) == TextDirection.rtl;
    final vertical = widget.onSwipeUp != null || _interactiveVertical;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => _downX = e.position.dx,
      child: GestureDetector(
        onHorizontalDragStart: _onHorizontalDragStart,
        onHorizontalDragUpdate: _onHorizontalDragUpdate,
        onHorizontalDragEnd: _onHorizontalDragEnd,
        onHorizontalDragCancel: _onHorizontalDragCancel,
        onVerticalDragStart: vertical ? _onVerticalDragStart : null,
        onVerticalDragUpdate: vertical ? _onVerticalDragUpdate : null,
        onVerticalDragEnd: vertical ? _onVerticalDragEnd : null,
        onVerticalDragCancel: _interactiveVertical
            ? _onVerticalDragCancel
            : null,
        child: widget.pinnedBuilder != null
            ? widget.pinnedBuilder!(context, (content) => _stage(content, true))
            : _stage(widget.child!, false),
      ),
    );
  }

  /// Content plus the neighbours that slide in beside it. With [clip] the
  /// stage clips them to its own box (the pinned frame stays still).
  Widget _stage(Widget content, bool clip) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = _width = constraints.maxWidth;
        return AnimatedBuilder(
          animation: _offset,
          child: content,
          builder: (context, child) {
            final dx = _offset.value;
            final nextShown = dx * _nextSide > 0.5;
            final prevShown = dx * _nextSide < -0.5;
            final next = nextShown ? widget.nextPreview : null;
            final previous = prevShown ? widget.previousPreview : null;
            // The neighbour sits on the side it arrives from.
            final nextAt = -_nextSide * (width + _neighborGap);
            return ClipRect(
              clipBehavior: clip && dx != 0 ? Clip.hardEdge : Clip.none,
              child: Stack(
                clipBehavior: Clip.none,
                fit: StackFit.passthrough,
                children: [
                  Transform.translate(offset: Offset(dx, 0), child: child),
                  if (next != null)
                    Positioned.fill(
                      child: Transform.translate(
                        offset: Offset(dx + nextAt, 0),
                        child: IgnorePointer(child: next),
                      ),
                    ),
                  if (previous != null)
                    Positioned.fill(
                      child: Transform.translate(
                        offset: Offset(dx - nextAt, 0),
                        child: IgnorePointer(child: previous),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
