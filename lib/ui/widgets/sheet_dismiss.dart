import 'package:flutter/material.dart';

import '../theme/oneui_style.dart';

/// One UI sheet shape: 28 px radius on the top corners.
const ShapeBorder oneUiSheetShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(
    top: Radius.circular(OneUiTokens.sheetRadius),
  ),
);

/// Closes a modal bottom sheet with a downward swipe, wherever it lands:
///
///  * on content that does not scroll (header, grabber, short lists, plain
///    text), a vertical drag moves the sheet;
///  * on a scrollable that is already at its top edge, a further downward pull
///    (the overscroll) moves the sheet instead of stalling or bouncing;
///  * while the list is scrolled down, a downward swipe scrolls it first.
///
/// The sheet is moved through the route's own animation, so the scrim fades
/// with it. Let go past half way or with a downward fling and the route pops
/// from where the finger left it; otherwise the sheet springs back.
///
/// Lists inside use clamping physics, so the sheet moves instead of the list
/// bouncing. Not for a [DraggableScrollableSheet], which already does this.
class DismissibleSheet extends StatefulWidget {
  const DismissibleSheet({super.key, required this.child});

  final Widget child;

  @override
  State<DismissibleSheet> createState() => _DismissibleSheetState();
}

class _DismissibleSheetState extends State<DismissibleSheet> {
  static const double _flingVelocity = 700;
  static const double _closeProgress = 0.5;

  /// True from the first pixel the sheet follows a finger until release.
  bool _dragging = false;

  // The route's own controller: the same one the sheet's built-in drag moves.
  // ignore: invalid_use_of_protected_member
  AnimationController? get _controller => ModalRoute.of(context)?.controller;

  double get _height {
    final h = context.size?.height ?? 0;
    return h > 0 ? h : MediaQuery.sizeOf(context).height;
  }

  void _dragBy(double dy) {
    final c = _controller;
    if (c == null || (!_dragging && !c.isCompleted)) return;
    _dragging = true;
    c.value = (c.value - dy / _height).clamp(0.0, 1.0);
  }

  void _dragEnd(double velocity) {
    if (!_dragging) return;
    _dragging = false;
    final c = _controller;
    if (c == null) return;
    if (velocity > _flingVelocity ||
        (velocity >= -_flingVelocity && c.value < _closeProgress)) {
      Navigator.of(context).maybePop();
    } else {
      c.forward();
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _dragBy(-n.overscroll);
    } else if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        _dragging) {
      // Dragging back up: the sheet returns before the list scrolls on.
      _dragBy(-(n.scrollDelta ?? 0));
    } else if (n is ScrollEndNotification && _dragging) {
      _dragEnd(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (d) => _dragBy(d.delta.dy),
      onVerticalDragEnd: (d) => _dragEnd(d.primaryVelocity ?? 0),
      onVerticalDragCancel: () => _dragEnd(0),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: ScrollConfiguration(
          behavior: behavior.copyWith(
            physics: const ClampingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// [showModalBottomSheet] with swipe-down-to-close wired in for every kind of
/// content (see [DismissibleSheet]). Use it for every bottom sheet.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool showDragHandle = false,
  Color? backgroundColor,
  double? elevation,
}) {
  final oneUi = context.oneUi;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    showDragHandle: showDragHandle,
    // One UI: an elevated, 28 px rounded top (no tint on the surface).
    backgroundColor: backgroundColor ?? oneUi?.elevated,
    shape: oneUi == null ? null : oneUiSheetShape,
    elevation: elevation,
    enableDrag: true,
    builder: (ctx) => DismissibleSheet(child: builder(ctx)),
  );
}
