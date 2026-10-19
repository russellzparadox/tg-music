import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/widgets/track_swipe.dart';

/// Frame-by-frame checks of the swipe engine. A host shows pages 0..count-1;
/// the test records, for every frame, where each page is drawn and which page
/// sits at the centre, then looks for jumps, flashes, slide-backs and holes.

const _screen = 400.0;
const _step = Duration(milliseconds: 16);

class Rig {
  Rig({this.late = 0, this.count = 5, this.start = 1, this.spring = false});

  /// Frames between the host's callback finishing and the new content.
  final int late;
  final int count;
  final int start;
  final bool spring;

  late final ValueNotifier<int> index = ValueNotifier<int>(start);
  int nexts = 0;
  int previouses = 0;
  int _pending = 0;
  int _since = 0;
  final List<double> vertical = [];
  final List<double> progress = [];

  Future<void> next() async {
    nexts++;
    _pending = 1;
    _since = 0;
  }

  Future<void> previous() async {
    previouses++;
    _pending = -1;
    _since = 0;
  }

  /// Advances the host's delayed swap by one frame.
  void tick() {
    if (_pending == 0) return;
    if (++_since > late) {
      index.value = (index.value + _pending).clamp(0, count - 1);
      _pending = 0;
      _since = 0;
    }
  }
}

class Frame {
  Frame(this.n, this.shown, this.xs, this.centre, this.centreX);
  final int n;
  final int shown;

  /// Rendered x of each page relative to the screen centre.
  final Map<int, double> xs;
  final int? centre;
  final double centreX;

  double? x(int page) => xs[page];
}

Widget _page(int i) => Container(
  width: double.infinity,
  height: 200,
  alignment: Alignment.center,
  color: Colors.teal,
  child: Text('Page $i'),
);

Widget host(Rig rig) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: Scaffold(
    body: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: _screen,
        child: ValueListenableBuilder<int>(
          valueListenable: rig.index,
          builder: (_, i, _) => TrackSwipe(
            contentKey: i,
            springRelease: rig.spring,
            nextPreview: i + 1 < rig.count ? _page(i + 1) : null,
            previousPreview: i > 0 ? _page(i - 1) : null,
            onNext: rig.next,
            onPrevious: rig.previous,
            onDragProgress: (p) => rig.progress.add(p),
            onVerticalDragUpdate: rig.vertical.add,
            child: _page(i),
          ),
        ),
      ),
    ),
  ),
);

Frame capture(WidgetTester t, Rig rig, int n) {
  final xs = <int, double>{};
  for (var p = 0; p < rig.count; p++) {
    final f = find.text('Page $p');
    if (f.evaluate().isEmpty) continue;
    xs[p] = t.getCenter(f).dx - _screen / 2;
  }
  int? centre;
  double centreX = double.infinity;
  xs.forEach((p, x) {
    if (x.abs() < centreX.abs()) {
      centreX = x;
      centre = p;
    }
  });
  return Frame(n, rig.index.value, xs, centre, centre == null ? 0 : centreX);
}

class Trace {
  Trace(this.t, this.rig);
  final WidgetTester t;
  final Rig rig;
  final List<Frame> frames = [];

  /// Event clock: advances one frame per pump and per move.
  int _ms = 1000;
  Duration get _now => Duration(milliseconds: _ms);

  /// One frame: pump, record, advance the host.
  Future<void> step() async {
    _ms += 16;
    await t.pump(_step);
    frames.add(capture(t, rig, frames.length));
    rig.tick();
  }

  Future<void> _move(TestGesture g, double dx) async {
    _ms += 16;
    await g.moveBy(Offset(dx, 0), timeStamp: _now);
  }

  Future<void> steps(int n) async {
    for (var i = 0; i < n; i++) {
      await step();
    }
  }

  /// Slow drag: [total] px at ~5 px per frame, then a pause so the release
  /// carries no velocity.
  Future<void> slowDrag(Finder on, double total) async {
    final g = await t.startGesture(t.getCenter(on));
    var moved = 0.0;
    while (moved.abs() < total.abs()) {
      final d = math.min(5.0, total.abs() - moved.abs()) * total.sign;
      await _move(g, d);
      moved += d;
      await step();
    }
    await steps(12);
    _ms += 16;
    await g.up(timeStamp: _now);
  }

  /// Fast fling: 40 px per frame, released while still moving.
  Future<void> fastDrag(Finder on, double total) async {
    final g = await t.startGesture(t.getCenter(on));
    var moved = 0.0;
    while (moved.abs() < total.abs()) {
      final d = math.min(40.0, total.abs() - moved.abs()) * total.sign;
      await _move(g, d);
      moved += d;
      await step();
    }
    _ms += 16;
    await g.up(timeStamp: _now);
  }
}

class Analysis {
  Analysis(this.frames, this.target, this.from);
  final List<Frame> frames;
  final int target;
  final int from;

  int? get swapAt {
    for (var i = 0; i < frames.length; i++) {
      if (frames[i].shown == target) return i;
    }
    return null;
  }

  /// First frame where the target page is centred at rest.
  int? get arrival {
    final end = swapAt ?? frames.length;
    for (var i = 0; i < end; i++) {
      final f = frames[i];
      if (f.centre == target && f.centreX.abs() <= 1.5) return i;
    }
    return null;
  }

  /// Frames after arrival and before the swap where the target is not
  /// centred at rest (the old song sliding back, or a drift).
  int get holeFrames {
    final a = arrival;
    if (a == null) return -1;
    final end = swapAt ?? frames.length;
    var n = 0;
    for (var i = a; i < end; i++) {
      final f = frames[i];
      if (f.centre != target || f.centreX.abs() > 1.5) n++;
    }
    return n;
  }

  /// Frames after the swap where something other than the new page is
  /// centred (a flash of the old song).
  int get flashFrames {
    final s = swapAt;
    if (s == null) return 0;
    var n = 0;
    for (var i = s; i < frames.length; i++) {
      if (frames[i].centre != target) n++;
    }
    return n;
  }

  /// Frames where the old page moved back towards the centre after it had
  /// left it.
  int get slideBackFrames {
    var n = 0;
    double? prev;
    for (final f in frames) {
      final x = f.x(from);
      if (x == null) continue;
      if (prev != null && x.abs() > 1 && x.abs() < prev.abs() - 1) n++;
      prev = x.abs();
    }
    return n;
  }

  /// Largest change of any page's position between two frames.
  double get maxStep {
    var m = 0.0;
    for (var i = 1; i < frames.length; i++) {
      frames[i].xs.forEach((p, x) {
        final before = frames[i - 1].xs[p];
        if (before != null) m = math.max(m, (x - before).abs());
      });
    }
    return m;
  }

  /// Position change of the target page across the swap frame; it should be
  /// zero (the neighbour that was centred is centred again, not moved).
  double get swapStep {
    final s = swapAt;
    if (s == null || s == 0) return 0;
    final now = frames[s].x(target);
    final before = frames[s - 1].x(target);
    if (now == null || before == null) return 0;
    return (now - before).abs();
  }

  String summary() =>
      'arrival=$arrival swap=$swapAt holes=$holeFrames flash=$flashFrames '
      'slideBack=$slideBackFrames swapStep=${swapStep.toStringAsFixed(1)} '
      'maxStep=${maxStep.toStringAsFixed(1)}';
}

void _expectCleanSkip(Analysis a) {
  expect(a.swapAt, isNotNull, reason: 'host never showed the new page');
  expect(a.arrival, isNotNull, reason: 'new page never settled centred');
  expect(a.holeFrames, 0, reason: 'old page came back before the swap');
  expect(a.flashFrames, 0, reason: 'old page flashed after the swap');
  expect(a.slideBackFrames, 0, reason: 'old page slid back in');
  expect(a.swapStep, lessThanOrEqualTo(1.5), reason: 'jump at the swap');
  expect(a.maxStep, lessThan(_screen / 4), reason: 'jump in one frame');
}

void main() {
  Future<Rig> pumpHost(WidgetTester tester, Rig rig) async {
    tester.view.physicalSize = const Size(_screen, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(host(rig));
    await tester.pump();
    return rig;
  }

  for (final late in [0, 5, 10]) {
    testWidgets(
      'a) left slow drag past threshold, host swaps $late frames late',
      (tester) async {
        final rig = await pumpHost(tester, Rig(late: late));
        final tr = Trace(tester, rig);
        await tr.slowDrag(find.text('Page 1'), -_screen * 0.5);
        await tr.steps(90);
        final a = Analysis(tr.frames, 2, 1);
        _expectCleanSkip(a);
        expect(rig.nexts, 1);
      },
    );

    testWidgets(
      'a) right slow drag past threshold, host swaps $late frames late',
      (tester) async {
        final rig = await pumpHost(tester, Rig(late: late));
        final tr = Trace(tester, rig);
        await tr.slowDrag(find.text('Page 1'), _screen * 0.5);
        await tr.steps(90);
        final a = Analysis(tr.frames, 0, 1);
        _expectCleanSkip(a);
        expect(rig.previouses, 1);
      },
    );

    testWidgets('b) left fast fling, host swaps $late frames late', (
      tester,
    ) async {
      final rig = await pumpHost(tester, Rig(late: late));
      final tr = Trace(tester, rig);
      await tr.fastDrag(find.text('Page 1'), -120);
      await tr.steps(90);
      final a = Analysis(tr.frames, 2, 1);
      // ignore: avoid_print
      _expectCleanSkip(a);
      expect(rig.nexts, 1);
    });
  }

  testWidgets('c) release below the threshold springs back, no skip', (
    tester,
  ) async {
    final rig = await pumpHost(tester, Rig());
    final tr = Trace(tester, rig);
    await tr.slowDrag(find.text('Page 1'), -_screen * 0.2);
    await tr.steps(60);
    expect(rig.nexts, 0);
    expect(rig.index.value, 1);
    expect(tr.frames.last.x(1)!.abs(), lessThan(0.5));
    // Monotonic return: once it starts back it never reverses.
    final xs = tr.frames.map((f) => f.x(1)!.abs()).toList();
    final peak = xs.indexOf(xs.reduce(math.max));
    expect(xs[peak], greaterThan(_screen * 0.1)); // it really was dragged
    for (var i = peak + 1; i < xs.length; i++) {
      expect(xs[i], lessThanOrEqualTo(xs[i - 1] + 1.5), reason: "frame $i");
    }
  });

  testWidgets('d) a second swipe during the first skip is accepted', (
    tester,
  ) async {
    final rig = await pumpHost(tester, Rig(late: 20, count: 6));
    final tr = Trace(tester, rig);
    await tr.fastDrag(find.text('Page 1'), -120);
    await tr.steps(30); // first slide done, waiting for the host
    await tr.fastDrag(find.text('Page 2'), -120);
    await tr.steps(120);
    expect(rig.nexts, 2);
    expect(rig.index.value, 3);
    expect(tr.frames.last.x(3)!.abs(), lessThan(0.5));
  });

  group('e) axis lock', () {
    testWidgets('horizontal first: vertical moves are ignored', (tester) async {
      final rig = await pumpHost(tester, Rig());
      final g = await tester.startGesture(
        tester.getCenter(find.text('Page 1')),
      );
      await g.moveBy(const Offset(-30, 0));
      await g.moveBy(const Offset(0, -40));
      await g.moveBy(const Offset(0, -40));
      await tester.pump(_step);
      await g.moveBy(const Offset(-40, 0));
      await tester.pump(_step);
      expect(rig.vertical, isEmpty);
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('vertical first: horizontal moves do not move the page', (
      tester,
    ) async {
      final rig = await pumpHost(tester, Rig());
      final g = await tester.startGesture(
        tester.getCenter(find.text('Page 1')),
      );
      await g.moveBy(const Offset(0, -30));
      await g.moveBy(const Offset(0, -30));
      await tester.pump(_step);
      final before = tester.getCenter(find.text('Page 1')).dx;
      await g.moveBy(const Offset(-120, 0));
      await tester.pump(_step);
      expect(rig.vertical, isNotEmpty);
      expect(tester.getCenter(find.text('Page 1')).dx, closeTo(before, 0.5));
      expect(find.text('Page 2'), findsNothing);
      await g.up();
      await tester.pumpAndSettle();
    });
  });
}
