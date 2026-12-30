import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';

/// Computed Y-axis bounds and clean tick interval so chart labels never
/// overlap, show unnecessary decimals, or get clipped at axis edges.
class NiceAxisRange {
  final double minY;
  final double maxY;
  final double interval;

  const NiceAxisRange({
    required this.minY,
    required this.maxY,
    required this.interval,
  });

  /// Computes a clean axis range with rounded steps (`1, 2, 5, 10, 20, 25, 50,
  /// 100, ...`) for the provided numeric [values].
  static NiceAxisRange compute(
    Iterable<double> values, {
    bool clampZero = true,
    int targetTicks = 4,
    double fallbackMax = 40.0,
    double minSpan = 4.0,
  }) {
    final finite = values.where((v) => v.isFinite).toList(growable: false);
    if (finite.isEmpty) {
      final interval = _niceStep(fallbackMax / math.max(1, targetTicks));
      final top = (fallbackMax / interval).ceil() * interval;
      return NiceAxisRange(minY: 0, maxY: top, interval: interval);
    }

    var rawMin = finite.reduce(math.min);
    var rawMax = finite.reduce(math.max);

    if (clampZero && rawMin >= 0) {
      rawMin = 0;
    }

    var span = rawMax - rawMin;
    if (span < minSpan) {
      if (clampZero && rawMin == 0) {
        rawMax = math.max(minSpan, rawMax * 1.25);
      } else {
        final mid = (rawMin + rawMax) / 2.0;
        rawMin = mid - minSpan / 2.0;
        rawMax = mid + minSpan / 2.0;
      }
      span = rawMax - rawMin;
    }

    final roughStep = span / math.max(1, targetTicks);
    final step = _niceStep(roughStep);

    var niceMin = (rawMin / step).floor() * step;
    if (clampZero && niceMin < 0 && finite.every((v) => v >= 0)) {
      niceMin = 0;
    }
    var niceMax = (rawMax / step).ceil() * step;
    if (niceMax <= rawMax && rawMax > 0) {
      niceMax += step;
    }
    if (niceMax - niceMin < step * 2) {
      niceMax = niceMin + step * 2;
    }

    return NiceAxisRange(
      minY: niceMin.toDouble(),
      maxY: niceMax.toDouble(),
      interval: step.toDouble(),
    );
  }

  /// Picks a human-friendly step size from the 1-2-2.5-5 × 10ⁿ sequence.
  static double _niceStep(double rough) {
    if (!rough.isFinite || rough <= 0) return 1.0;
    if (rough < 1.0) {
      // Allow clean 0.5 step only for very small ranges; otherwise use 1.
      return rough <= 0.5 ? 0.5 : 1.0;
    }
    final exponent = (math.log(rough) / math.ln10).floor();
    final magnitude = math.pow(10, exponent).toDouble();
    final fraction = rough / magnitude;
    final double niceFraction;
    if (fraction <= 1.0) {
      niceFraction = 1.0;
    } else if (fraction <= 2.0) {
      niceFraction = 2.0;
    } else if (fraction <= 2.5) {
      niceFraction = 2.5;
    } else if (fraction <= 5.0) {
      niceFraction = 5.0;
    } else {
      niceFraction = 10.0;
    }
    return niceFraction * magnitude;
  }

  /// Formats a tick label without unnecessary decimals (e.g. `12`, not `12.0`).
  static String formatLabel(double value, {String suffix = ''}) {
    if (!value.isFinite) return '';
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.001) {
      return '${rounded.toInt()}$suffix';
    }
    return '${value.toStringAsFixed(1)}$suffix';
  }

  /// Returns true when a tick lies so close to the top/bottom axis edge that
  /// rendering it would risk clipping or crowding the neighboring tick.
  static bool shouldSkipEdge(double value, TitleMeta meta) {
    final span = meta.max - meta.min;
    if (span <= 0) return false;
    final distMin = (value - meta.min).abs();
    final distMax = (meta.max - value).abs();
    final isExactMin = distMin < 1e-6;
    final isExactMax = distMax < 1e-6;
    if (isExactMin || isExactMax) return false;
    return distMin < span * 0.08 || distMax < span * 0.08;
  }
}
