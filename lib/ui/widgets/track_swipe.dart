import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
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

/// How long a committed skip waits for the host to swap in the new content
/// after the host's callback has finished, before it gives up and springs back.
const Duration _holdTimeout = Duration(milliseconds: 1500);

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
  /// Horizontal offset in px of the content. Follows the finger and drives the
  /// animations. Neighbours sit at offset +/- (content width + gap).
  late final AnimationController _offset = AnimationController.unbounded(
    vsync: this,
  )..addListener(_onOffsetChanged);

  /// Where the content rests. 0 normally; after a committed skip it is the
  /// neighbour's offset (the neighbour is already centred, the old content is
  /// off to the side) until the host swaps the new content in. Then the offset
  /// is shifted by this amount, so nothing moves.
  double _rest = 0;

  /// The committed slide-out is running: drags are ignored until it lands.
  bool _sliding = false;

  /// A committed skip is waiting for the host's new contentKey.
  Completer<void>? _awaiting;

  /// Completes when the current skip's wait is over (swapped or given up).
  Future<void>? _holdOver;

  /// Ticks the hold timeout (see [_awaitContent]).
  Timer? _holdTimer;

  /// Finger is down on a horizontal drag that this widget owns.
  bool _dragging = false;

  /// Completes when the finger lifts (used while a hold waits on a drag).
  Completer<void>? _dragEnd;

  /// Invalidates the completion of earlier springs: a new drag grabs the
  /// content, and a spring that was interrupted must not reset the offset.
  int _gen = 0;

  double _verticalDrag = 0;

  /// Width of the swipe area from the last layout (fallback for [_contentWidth]).
  double _width = 0;

  /// Width of the content from its own layout (see [_SizeReport]); the
  /// neighbours are the same size, so this is the distance a skip travels.
  /// Recorded during layout, never read from the tree during a build: a
  /// GlobalKey lookup there can hit an element that is being unmounted.
  double _measuredWidth = 0;

  bool get _hasNext => widget.nextPreview != null;
  bool get _hasPrevious => widget.previousPreview != null;

  /// Right-to-left: the pager is mirrored, so a swipe towards the right
  /// brings the next track in.
  bool _rtl = false;

  /// Sign of the offset that brings the next track in.
  double get _nextSide => _rtl ? 1 : -1;

  double get _contentWidth => _measuredWidth > 0 ? _measuredWidth : _width;

  /// Distance a skip travels, and where a neighbour waits beside the content.
  /// Pinned (the content is clipped to a stage) it is the whole stage or the
  /// content, whichever is wider, so the outgoing content ends fully outside
  /// the clip whichever way it leaves. Free-standing it is the content's own
  /// measured width (the big artwork).
  bool get _pinned => widget.pinnedBuilder != null;
  double get _travel => _pinned
      ? (_width > _contentWidth ? _width : _contentWidth)
      : _contentWidth;

  @override
  void didUpdateWidget(TrackSwipe old) {
    super.didUpdateWidget(old);
    if (widget.contentKey == old.contentKey) return;
    final waiting = _awaiting;
    if (waiting != null && !waiting.isCompleted) {
      // The neighbour that is centred now is the content. Re-base the offset
      // on it: at rest that is exactly 0, and a finger still on the screen
      // keeps its place on the new content.
      _holdTimer?.cancel();
      _holdTimer = null;
      _gen++;
      _offset.stop();
      _offset.value -= _rest;
      _rest = 0;
      waiting.complete();
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    // Recenter the stereo pan and restore the volume if the widget goes away
    // mid-drag.
    widget.onDragProgress?.call(0);
    final idle = !_sliding && _awaiting == null;
    _awaiting?.complete();
    _offset.dispose();
    if (idle) widget.onSettled?.call();
    super.dispose();
  }

  void _onOffsetChanged() {
    final width = _travel;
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
    // A drag may grab content that is still springing back or waiting for
    // the host; only the committed slide-out ignores the finger.
    _dragging = !_edgeDrag && !_sliding;
    if (!_dragging) return;
    _gen++;
    _offset.stop();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final from = _offset.value;
    final delta = details.delta.dx;
    final to = from + delta;
    // Relative to rest: which way the finger pulls, and whether that side
    // has a track.
    final rel = to - _rest;
    final blocked = rel * _nextSide > 0
        ? !_hasNext
        : (rel != 0 && !_hasPrevious);
    // Resistance only while pulling away from rest on a blocked side.
    _offset.value = blocked && rel.abs() > (from - _rest).abs()
        ? from + delta * _rubberBand
        : to;
  }

  void _endDrag() {
    _dragging = false;
    _dragEnd?.complete();
    _dragEnd = null;
  }

  void _onHorizontalDragCancel() {
    if (!_dragging) return;
    _endDrag();
    widget.onDragEnd?.call();
    _springBack(0);
  }

  /// Springs the offset back to rest, then tells the host the gesture is
  /// over (unless a skip is still waiting for its content).
  void _springBack(double velocity) {
    final gen = ++_gen;
    if (reduceMotion(context)) {
      _offset.value = _rest;
      if (_awaiting == null) widget.onSettled?.call();
      return;
    }
    _offset
        .animateWith(
          SpringSimulation(
            SpringDescription.withDampingRatio(
              mass: 1,
              stiffness: 420,
              ratio: 0.75,
            ),
            _offset.value,
            _rest,
            velocity,
          ),
        )
        .whenComplete(() {
          if (gen != _gen || !mounted) return;
          _offset.value = _rest; // exactly at rest, whatever the spring left
          if (_awaiting == null) widget.onSettled?.call();
        })
        // Cancelled when the widget is disposed mid-spring.
        .catchError((Object _) {});
  }

  Future<void> _onHorizontalDragEnd(DragEndDetails details) async {
    final wasDragging = _dragging;
    _endDrag();
    if (!wasDragging) return;
    widget.onDragEnd?.call();
    final width = _travel;
    final vx = details.primaryVelocity ?? 0;
    final dx = _offset.value - _rest;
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
    // A new skip waits until the previous one has handed over its content.
    final pending = _holdOver;
    if (pending != null) {
      await pending;
      if (!mounted) return;
    }
    if (forward ? !_hasNext : !_hasPrevious) {
      // No neighbour that way: nothing to skip to.
      _springBack(vx);
      return;
    }
    await _skip(forward, vx, _travel);
  }

  /// Slides the content out to the neighbour, tells the host, and then holds
  /// the neighbour in place until the host swaps the new content in.
  Future<void> _skip(bool forward, double vx, double width) async {
    final callback = forward ? widget.onNext : widget.onPrevious;
    final target = (forward ? _nextSide : -_nextSide) * width;
    final over = Completer<void>();
    _holdOver = over.future;
    _sliding = true;
    _gen++;
    try {
      HapticFeedback.selectionClick();
      widget.onSwipeCommit?.call(forward);
      if (reduceMotion(context)) {
        _offset.value = target;
      } else if (widget.springRelease) {
        // Continue the finger's velocity (only towards the target, so it
        // never starts by moving away) and land on the neighbour.
        final v = vx * target > 0 ? vx : 0.0;
        await _offset
            .animateWith(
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
            )
            .catchError((Object _) {}); // cancelled by dispose: handled below
      } else {
        await _offset
            .animateTo(
              target,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeIn,
            )
            .catchError((Object _) {});
      }
      _sliding = false;
      if (!mounted) {
        widget.onDragProgress?.call(0);
        widget.onSettled?.call();
        return;
      }

      // Optimistic pager: the neighbour is centred now and stays there until
      // the host swaps the content (didUpdateWidget re-bases the offset then,
      // with no flash). The old content stays off to the side meanwhile.
      _offset.value = target;
      _rest = target;
      final changed = _awaiting = Completer<void>();
      final done = Future<void>.sync(() => callback?.call())
          .catchError((Object _) {});
      unawaited(done.whenComplete(() => widget.onSettled?.call()));
      final swapped = await _awaitContent(changed, done);
      _awaiting = null;
      if (!swapped && mounted) {
        // The host kept the same content (e.g. a restart): bring it back.
        _rest = 0;
        _springBack(0);
      }
    } finally {
      _sliding = false;
      _awaiting = null;
      _holdTimer?.cancel();
      _holdTimer = null;
      over.complete();
      _holdOver = null;
    }
  }

  /// Waits until the host swaps the content ([changed]) or gives up
  /// [_holdTimeout] after the callback [done] has finished. While a finger is
  /// still down the wait goes on, so a grabbed neighbour is never yanked away.
  Future<bool> _awaitContent(Completer<void> changed, Future<void> done) async {
    final expired = Completer<void>();
    void arm() {
      _holdTimer?.cancel();
      _holdTimer = Timer(_holdTimeout, () {
        _holdTimer = null;
        if (changed.isCompleted || expired.isCompleted) return;
        if (_dragging) {
          arm();
        } else {
          expired.complete();
        }
      });
    }

    unawaited(
      done.then((_) {
        if (!changed.isCompleted) arm();
      }),
    );
    await Future.any<void>([changed.future, expired.future]);
    _holdTimer?.cancel();
    _holdTimer = null;
    return changed.isCompleted;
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
      // Translucent: the whole swipe area takes the drag, also where the
      // content has moved away and only a (non-hit-testable) neighbour is
      // showing.
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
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
        _width = constraints.maxWidth;
        return AnimatedBuilder(
          animation: _offset,
          child: _SizeReport(
            onSize: (size) => _measuredWidth = size.width,
            child: content,
          ),
          builder: (context, child) {
            final dx = _offset.value;
            final nextShown = dx * _nextSide > 0.5;
            final prevShown = dx * _nextSide < -0.5;
            final next = nextShown ? widget.nextPreview : null;
            final previous = prevShown ? widget.previousPreview : null;
            final w = _travel;
            // The gap closes as the content leaves, so a neighbour that is
            // centred has no gap: swapping it in changes nothing on screen.
            final p = w > 0 ? (dx.abs() / w).clamp(0.0, 1.0) : 1.0;
            final gap = _neighborGap * (1 - p);
            // The neighbour sits on the side it arrives from.
            final nextAt = -_nextSide * (w + gap);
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

/// Reports the laid-out size of its child, during layout. The callback only
/// stores the number; it never touches the tree.
class _SizeReport extends SingleChildRenderObjectWidget {
  const _SizeReport({required this.onSize, required super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReport(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSizeReport renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _RenderSizeReport extends RenderProxyBox {
  _RenderSizeReport(this.onSize);

  ValueChanged<Size> onSize;

  @override
  void performLayout() {
    super.performLayout();
    onSize(size);
  }
}
