import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../core/chart_axis_helper.dart';
import '../core/theme.dart';
import '../models/sensor_reading.dart';
import 'chart_card.dart';

/// Shared time-series trend chart for ESP32 sensor readings using actual
/// recorded timestamps. Renders an honest empty notice when no valid samples
/// exist — never fabricates or interpolates fake points.
class TelemetryTrendChart extends StatelessWidget {
  final String title;
  final String unit;
  final Color lineColor;
  final List<SensorReading> readings;
  final double? Function(SensorReading reading) valueExtractor;
  final String emptyTitle;
  final String emptyDetail;
  final double height;
  final int maxPoints;
  final bool showSubDayDates;

  const TelemetryTrendChart({
    super.key,
    required this.title,
    required this.unit,
    required this.lineColor,
    required this.readings,
    required this.valueExtractor,
    required this.emptyTitle,
    required this.emptyDetail,
    this.height = 190,
    this.maxPoints = 60,
    this.showSubDayDates = false,
  });

  @override
  Widget build(BuildContext context) {
    final samples = <({DateTime at, double value})>[];
    for (final r in readings) {
      final v = valueExtractor(r);
      if (v != null && v.isFinite) {
        samples.add((at: r.receivedAt, value: v));
      }
    }
    samples.sort((a, b) => a.at.compareTo(b.at));
    final series = samples.length > maxPoints
        ? samples.sublist(samples.length - maxPoints)
        : samples;

    final resolvedTitle = unit.isEmpty ? title : '$title ($unit)';

    if (series.isEmpty) {
      return ChartCard(
        title: resolvedTitle,
        height: height,
        chart: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.show_chart_rounded,
                  size: 26,
                  color: AppTheme.sageGrey,
                ),
                const SizedBox(height: 6),
                Text(
                  emptyTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  emptyDetail,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecond,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final startMs = series.first.at.millisecondsSinceEpoch.toDouble();
    final endMs = series.last.at.millisecondsSinceEpoch.toDouble();
    final spanMs = math.max(endMs - startMs, 1000.0);
    final useIndexAxis = spanMs <= 1000.0 || series.length == 1;

    final spots = <FlSpot>[];
    var minY = double.infinity;
    var maxY = -double.infinity;
    for (var i = 0; i < series.length; i++) {
      final s = series[i];
      final x = useIndexAxis
          ? i.toDouble()
          : (s.at.millisecondsSinceEpoch.toDouble() - startMs) / 1000.0;
      spots.add(FlSpot(x, s.value));
      if (s.value < minY) minY = s.value;
      if (s.value > maxY) maxY = s.value;
    }

    final axis = NiceAxisRange.compute(
      spots.map((s) => s.y),
      clampZero: minY >= 0,
      targetTicks: 4,
    );
    final maxX = useIndexAxis ? math.max(1.0, (series.length - 1).toDouble()) : (spanMs / 1000.0);
    final xInterval = math.max(maxX / 4.0, 1.0);

    return ChartCard(
      title: resolvedTitle,
      height: height,
      chart: LineChart(
        LineChartData(
          minX: 0,
          maxX: maxX,
          minY: axis.minY,
          maxY: axis.maxY,
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              preventCurveOverShooting: true,
              color: lineColor,
              barWidth: 2.5,
              dotData: FlDotData(show: series.length <= 12),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  colors: [
                    lineColor.withValues(alpha: 0.22),
                    lineColor.withValues(alpha: 0.0),
                  ],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ],
          titlesData: FlTitlesData(
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 44,
                interval: axis.interval,
                getTitlesWidget: (val, meta) {
                  if (NiceAxisRange.shouldSkipEdge(val, meta)) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      NiceAxisRange.formatLabel(val),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppTheme.textSecond,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 26,
                interval: xInterval,
                getTitlesWidget: (val, meta) {
                  if (val < 0 || val > maxX) return const SizedBox.shrink();
                  final dt = useIndexAxis
                      ? series[val.round().clamp(0, series.length - 1)].at
                      : DateTime.fromMillisecondsSinceEpoch(
                          (startMs + val * 1000.0).round(),
                        );
                  final hh = dt.hour.toString().padLeft(2, '0');
                  final mm = dt.minute.toString().padLeft(2, '0');
                  final label = showSubDayDates
                      ? '${dt.day}/${dt.month}'
                      : '$hh:$mm';
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 9,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  );
                },
              ),
            ),
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
          ),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) =>
                const FlLine(color: AppTheme.divider, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
        ),
      ),
    );
  }
}
