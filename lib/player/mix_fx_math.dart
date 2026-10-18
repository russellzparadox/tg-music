import 'dart:math' as math;

import 'mix_fx.dart';

/// Pure-Dart mirror of the Java MixFxProcessor math (RBJ biquads, ramp shapes,
/// echo). Used for tests and offline reasoning; keep in sync with
/// packages/just_audio/.../MixFxProcessor.java.
class MixFxMath {
  MixFxMath._();

  static const double butterworthQ = 0.70710678118654752;
  static const double shelfHz = 150;
  static const double echoFeedback = 0.45;
  static const double maxEchoSeconds = 2;

  /// Coefficients are recomputed this often (in samples) while ramping.
  static const int coefInterval = 32;

  static double neutral(FxParam p) => switch (p) {
    FxParam.gain => 1,
    FxParam.lowCutHz => 20,
    FxParam.highCutHz => 20000,
    FxParam.bassDb => 0,
    FxParam.echoWet => 0,
    FxParam.echoMs => 400,
  };

  static double minOf(FxParam p) => switch (p) {
    FxParam.gain => 0,
    FxParam.lowCutHz => 20,
    FxParam.highCutHz => 500,
    FxParam.bassDb => -40,
    FxParam.echoWet => 0,
    FxParam.echoMs => 1,
  };

  static double maxOf(FxParam p) => switch (p) {
    FxParam.gain => 1,
    FxParam.lowCutHz => 2000,
    FxParam.highCutHz => 20000,
    FxParam.bassDb => 3,
    FxParam.echoWet => 0.6,
    FxParam.echoMs => 2000,
  };

  static double clampParam(FxParam p, double v) =>
      v.isNaN ? neutral(p) : v.clamp(minOf(p), maxOf(p)).toDouble();

  /// Value of [param] at progress [t] (0..1] of a ramp [from] -> [to].
  /// `step` holds [from] until the end. Cutoffs (and `exp`) interpolate in log
  /// space when both ends are positive.
  static double rampValue(
    FxParam param,
    FxShape shape,
    double from,
    double to,
    double t,
  ) {
    if (t >= 1) return to;
    if (shape == FxShape.step) return from;
    var u = t;
    if (shape == FxShape.sCurve) u = t * t * (3 - 2 * t);
    if (shape == FxShape.eqIn) u = math.sin(t * math.pi / 2);
    if (shape == FxShape.eqOut) u = 1 - math.cos(t * math.pi / 2);
    final wantsLog =
        param == FxParam.lowCutHz ||
        param == FxParam.highCutHz ||
        shape == FxShape.exp;
    if (wantsLog && from > 0 && to > 0) {
      return from * math.pow(to / from, u).toDouble();
    }
    return from + (to - from) * u;
  }
}

/// RBJ biquad (transposed direct form II), one channel.
class Biquad {
  Biquad._(this.b0, this.b1, this.b2, this.a1, this.a2);

  factory Biquad.passthrough() => Biquad._(1, 0, 0, 0, 0);

  factory Biquad.highPass(double hz, double fs) {
    final w0 = _w0(hz, fs);
    final c = math.cos(w0);
    final alpha = math.sin(w0) / (2 * MixFxMath.butterworthQ);
    return _norm(
      (1 + c) / 2,
      -(1 + c),
      (1 + c) / 2,
      1 + alpha,
      -2 * c,
      1 - alpha,
    );
  }

  factory Biquad.lowPass(double hz, double fs) {
    final w0 = _w0(hz, fs);
    final c = math.cos(w0);
    final alpha = math.sin(w0) / (2 * MixFxMath.butterworthQ);
    return _norm((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha);
  }

  /// Low shelf, slope S = 1.
  factory Biquad.lowShelf(double hz, double db, double fs) {
    final a = math.pow(10, db / 40).toDouble();
    final w0 = _w0(hz, fs);
    final c = math.cos(w0);
    final alpha = math.sin(w0) / 2 * math.sqrt(2);
    final t = 2 * math.sqrt(a) * alpha;
    return _norm(
      a * ((a + 1) - (a - 1) * c + t),
      2 * a * ((a - 1) - (a + 1) * c),
      a * ((a + 1) - (a - 1) * c - t),
      (a + 1) + (a - 1) * c + t,
      -2 * ((a - 1) + (a + 1) * c),
      (a + 1) + (a - 1) * c - t,
    );
  }

  static double _w0(double hz, double fs) =>
      2 * math.pi * math.max(5.0, math.min(hz, fs * 0.45)) / fs;

  static Biquad _norm(
    double b0,
    double b1,
    double b2,
    double a0,
    double a1,
    double a2,
  ) => Biquad._(b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0);

  final double b0, b1, b2, a1, a2;
  double _z1 = 0, _z2 = 0;

  double process(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }

  /// Magnitude response in dB at [hz].
  double magnitudeDb(double hz, double fs) {
    final w = 2 * math.pi * hz / fs;
    final cw = math.cos(w), sw = math.sin(w);
    final c2 = math.cos(2 * w), s2 = math.sin(2 * w);
    final nr = b0 + b1 * cw + b2 * c2, ni = -(b1 * sw + b2 * s2);
    final dr = 1 + a1 * cw + a2 * c2, di = -(a1 * sw + a2 * s2);
    final mag = math.sqrt((nr * nr + ni * ni) / (dr * dr + di * di));
    return 20 * math.log(mag) / math.ln10;
  }
}

/// A tiny mono per-sample model of the whole Java processor: ramps, filters
/// with coefficients refreshed every [MixFxMath.coefInterval] samples, then
/// the feedback echo. Order: gain, high-pass, low-pass, low-shelf, echo.
class MixFxSim {
  MixFxSim(this.sampleRate) {
    for (final p in FxParam.values) {
      _cur[p] = MixFxMath.neutral(p);
    }
    _refreshFilters();
    _delay = List<double>.filled(
      (MixFxMath.maxEchoSeconds * sampleRate).floor() + 1,
      0,
    );
  }

  final double sampleRate;
  final Map<FxParam, double> _cur = <FxParam, double>{};
  final Map<FxParam, _Ramp> _ramps = <FxParam, _Ramp>{};
  Biquad? _hp, _lp, _sh;
  int _countdown = 0;
  late List<double> _delay;
  int _w = 0;
  bool _echoOn = false;

  double value(FxParam p) => _cur[p]!;

  void automate(
    FxParam p,
    double target, {
    int rampMs = 0,
    FxShape shape = FxShape.linear,
  }) {
    final t = MixFxMath.clampParam(p, target);
    final n = (rampMs * sampleRate / 1000).round();
    if (p == FxParam.echoMs || n < 1) {
      _cur[p] = t;
      _ramps.remove(p);
    } else {
      _ramps[p] = _Ramp(_cur[p]!, t, n, shape);
    }
    _countdown = 0;
  }

  void reset({int rampMs = 150}) {
    for (final p in FxParam.values) {
      if (p == FxParam.echoMs) continue;
      automate(p, MixFxMath.neutral(p), rampMs: rampMs);
    }
  }

  void _refreshFilters() {
    final lc = _cur[FxParam.lowCutHz]!;
    final hc = _cur[FxParam.highCutHz]!;
    final bd = _cur[FxParam.bassDb]!;
    _hp = lc > 20.5 ? Biquad.highPass(lc, sampleRate) : null;
    _lp = hc < 19990 ? Biquad.lowPass(hc, sampleRate) : null;
    _sh = bd.abs() > 0.01
        ? Biquad.lowShelf(MixFxMath.shelfHz, bd, sampleRate)
        : null;
    _countdown = MixFxMath.coefInterval;
  }

  double process(double x) {
    if (_ramps.isNotEmpty) {
      for (final p in _ramps.keys.toList()) {
        final r = _ramps[p]!;
        r.pos++;
        _cur[p] = MixFxMath.rampValue(p, r.shape, r.from, r.to, r.pos / r.len);
        if (r.pos >= r.len) _ramps.remove(p);
      }
    }
    if (--_countdown <= 0) _refreshFilters();
    var v = x * _cur[FxParam.gain]!;
    // Keep filter state across refreshes: swap in new coefficients only.
    v = _run(v);
    final wet = _cur[FxParam.echoWet]!;
    final echo = wet > 0.0005;
    if (echo) {
      if (!_echoOn) {
        _delay.fillRange(0, _delay.length, 0);
        _w = 0;
      }
      var d = (_cur[FxParam.echoMs]! * sampleRate / 1000).round();
      d = d.clamp(1, _delay.length - 1);
      final r = (_w - d + _delay.length) % _delay.length;
      final delayed = _delay[r];
      _delay[_w] = v + MixFxMath.echoFeedback * delayed;
      v += wet * delayed;
      _w = (_w + 1) % _delay.length;
    }
    _echoOn = echo;
    return v;
  }

  // Filter memory lives in the state holders below.
  final _FilterMem _mem = _FilterMem();

  double _run(double v) {
    var y = v;
    if (_hp != null) y = _mem.hp.step(_hp!, y);
    if (_lp != null) y = _mem.lp.step(_lp!, y);
    if (_sh != null) y = _mem.sh.step(_sh!, y);
    return y;
  }
}

class _Ramp {
  _Ramp(this.from, this.to, this.len, this.shape);
  final double from, to;
  final int len;
  final FxShape shape;
  int pos = 0;
}

class _Mem {
  double z1 = 0, z2 = 0;
  double step(Biquad f, double x) {
    final y = f.b0 * x + z1;
    z1 = f.b1 * x - f.a1 * y + z2;
    z2 = f.b2 * x - f.a2 * y;
    return y;
  }
}

class _FilterMem {
  final _Mem hp = _Mem(), lp = _Mem(), sh = _Mem();
}
