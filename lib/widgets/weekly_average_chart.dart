import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../models/daily_readings.dart';
import '../models/weekly_metric.dart';

const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _weekday(DateTime d) => _weekdays[d.weekday - 1];
String _shortDate(DateTime d) => '${_weekday(d)} ${d.day} ${_months[d.month - 1]}';

/// WeeklyAverageChart — line chart of daily averages from actual stored readings
/// over the last 7 calendar days.
///
/// Days without stored samples are drawn as gaps (never as zero) and excluded
/// from the 7-day average. When no historical data exists yet for the selected
/// metric, an informative empty state is shown.
class WeeklyAverageChart extends StatefulWidget {
  final List<DailyReadings> days;
  final WeeklyMetric initialMetric;

  const WeeklyAverageChart({
    super.key,
    required this.days,
    this.initialMetric = WeeklyMetric.temperature,
  });

  @override
  State<WeeklyAverageChart> createState() => _WeeklyAverageChartState();
}

class _WeeklyAverageChartState extends State<WeeklyAverageChart> {
  late WeeklyMetric _metric = widget.initialMetric;

  @override
  Widget build(BuildContext context) {
    final metric = _metric;
    final days = widget.days;
    final averages = days.map((d) => d.average(metric)).toList();
    final validCount = averages.whereType<double>().length;
    final periodAvg = DailyReadings.periodAverage(days, metric);

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${metric.title} (${metric.unit})',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Daily averages from stored readings · last 7 days',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 14),
          _MetricSelector(
            selected: metric,
            onChanged: (m) => setState(() => _metric = m),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.bgSubtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Row(
              children: [
                Icon(metric.icon, size: 18, color: AppTheme.primaryDarkBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    periodAvg == null
                        ? 'No data recorded in this period'
                        : '7-day average: ${periodAvg.toStringAsFixed(metric.decimals)} ${metric.unit}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: periodAvg == null
                          ? AppTheme.textSecond
                          : AppTheme.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '$validCount of ${days.length} days',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecond,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 210,
            child: validCount == 0
                ? Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTheme.bgDeep,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.divider),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.timeline_rounded,
                          size: 28,
                          color: AppTheme.disabled,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No historical ${metric.shortLabel.toLowerCase()} data yet',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Readings are stored automatically while connected to the ESP32 sensor node.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecond,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      if (!constraints.maxWidth.isFinite ||
                          constraints.maxWidth < 80) {
                        return const SizedBox.shrink();
                      }
                      return LineChart(_chartData(metric, days, averages));
                    },
                  ),
          ),
        ],
      ),
    );
  }

  LineChartData _chartData(
    WeeklyMetric metric,
    List<DailyReadings> days,
    List<double?> averages,
  ) {
    final values = averages.whereType<double>().toList();
    final minV = values.reduce(math.min);
    final maxV = values.reduce(math.max);
    final range = maxV - minV;
    final pad = range == 0 ? math.max(maxV.abs() * 0.05, 1.0) : range * 0.25;

    var minY = minV - pad;
    var maxY = maxV + pad;
    if (minV >= 0 && minY < 0) minY = 0;
    if (metric == WeeklyMetric.humidity) {
      minY = math.max(0, minY);
      maxY = math.min(100, maxY);
    }
    var interval = (maxY - minY) / 4;
    if (interval <= 0) interval = 1;
    final axisDecimals = interval >= 5 ? 0 : (interval >= 0.5 ? 1 : 2);

    final spots = [
      for (var i = 0; i < averages.length; i++)
        averages[i] == null ? FlSpot.nullSpot : FlSpot(i.toDouble(), averages[i]!),
    ];

    const axisStyle = TextStyle(
      fontSize: 10,
      color: AppTheme.textSecond,
      fontWeight: FontWeight.w500,
    );

    return LineChartData(
      minX: 0,
      maxX: (days.length - 1).toDouble(),
      minY: minY,
      maxY: maxY,
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: true,
          curveSmoothness: 0.28,
          preventCurveOverShooting: true,
          color: AppTheme.primaryDarkBlue,
          barWidth: 2.5,
          dotData: FlDotData(
            show: true,
            getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
              radius: 3.5,
              color: AppTheme.primaryDarkBlue,
              strokeWidth: 2,
              strokeColor: AppTheme.bgCard,
            ),
          ),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              colors: [
                AppTheme.daylightBlue.withValues(alpha: 0.42),
                AppTheme.veryLightSky.withValues(alpha: 0.0),
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ],
      titlesData: FlTitlesData(
        leftTitles: AxisTitles(
          axisNameSize: 20,
          axisNameWidget: Text(metric.unit, style: axisStyle),
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 44,
            interval: interval,
            getTitlesWidget: (value, meta) => Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                value.toStringAsFixed(axisDecimals),
                style: axisStyle,
                textAlign: TextAlign.right,
              ),
            ),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            interval: 1,
            reservedSize: 40,
            getTitlesWidget: (value, meta) {
              if (value != value.roundToDouble()) return const SizedBox.shrink();
              final i = value.toInt();
              if (i < 0 || i >= days.length) return const SizedBox.shrink();
              final d = days[i];
              final missing = averages[i] == null;
              final color = missing ? AppTheme.disabled : AppTheme.textPrimary;
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _weekday(d.date),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    Text(
                      missing ? '—' : '${d.date.day}',
                      style: const TextStyle(fontSize: 9, color: AppTheme.textSecond),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      ),
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        horizontalInterval: interval,
        getDrawingHorizontalLine: (_) =>
            const FlLine(color: AppTheme.divider, strokeWidth: 1),
      ),
      borderData: FlBorderData(show: false),
      lineTouchData: LineTouchData(
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor: (_) => AppTheme.bgCard,
          fitInsideHorizontally: true,
          fitInsideVertically: true,
          getTooltipItems: (touchedSpots) => touchedSpots.map((s) {
            final i = s.x.round().clamp(0, days.length - 1);
            final d = days[i];
            final n = d.sampleCount(metric);
            return LineTooltipItem(
              '${_shortDate(d.date)}\n',
              const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecond,
                fontWeight: FontWeight.w500,
              ),
              children: [
                TextSpan(
                  text: '${s.y.toStringAsFixed(metric.decimals)} ${metric.unit}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryDarkBlue,
                  ),
                ),
                TextSpan(
                  text: '\navg of $n readings',
                  style: const TextStyle(fontSize: 10, color: AppTheme.textSecond),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _MetricSelector extends StatelessWidget {
  final WeeklyMetric selected;
  final ValueChanged<WeeklyMetric> onChanged;

  const _MetricSelector({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final m in WeeklyMetric.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(m.shortLabel),
                selected: m == selected,
                showCheckmark: false,
                avatar: Icon(
                  m.icon,
                  size: 14,
                  color: m == selected ? Colors.white : AppTheme.iconInactive,
                ),
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: m == selected ? FontWeight.w700 : FontWeight.w600,
                  color: m == selected ? Colors.white : AppTheme.textSecond,
                ),
                backgroundColor: AppTheme.bgDeep,
                selectedColor: AppTheme.primaryDarkBlue,
                side: BorderSide(
                  color: m == selected ? AppTheme.primaryDarkBlue : AppTheme.divider,
                ),
                onSelected: (_) => onChanged(m),
              ),
            ),
        ],
      ),
    );
  }
}
