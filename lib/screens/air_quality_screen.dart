import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/chart_axis_helper.dart';
import '../core/theme.dart';
import '../models/air_quality_data.dart';
import '../providers/air_quality_provider.dart';
import '../widgets/data_source_widgets.dart';

/// Air Quality screen displaying the six individual pollutant estimates from
/// Open-Meteo for Hosur, Tamil Nadu (`12.735°N, 77.829°E`).
///
/// Explicitly separates estimated environmental data from physical sensors and
/// does NOT convert pollutants into an AQI score.
class AirQualityScreen extends StatelessWidget {
  const AirQualityScreen({super.key});

  String _formatUpdated(DateTime? dt) {
    if (dt == null) return 'Not updated yet';
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} · $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final aq = context.watch<AirQualityProvider>();
    final snap = aq.snapshot;

    final upcoming = snap?.upcomingHours(count: 24) ?? const <HourlyAirQualityPoint>[];
    final hasPm25Series = upcoming.any((p) => p.pm25 != null);
    final hasPm10Series = upcoming.any((p) => p.pm10 != null);
    final hasAnyPollutantValue = snap != null &&
        [snap.pm25, snap.pm10, snap.co, snap.no2, snap.so2, snap.o3]
            .any((v) => v != null);

    return RefreshIndicator(
      color: AppTheme.primaryDarkBlue,
      backgroundColor: AppTheme.bgCard,
      onRefresh: () => aq.refresh(),
      child: SingleChildScrollView(
        key: const Key('air_quality_screen'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Air Quality',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            const SourceOriginBadge(
                              label: 'Estimated environmental data · Open-Meteo',
                              icon: Icons.air_rounded,
                              color: AppTheme.secondaryBlue,
                              backgroundColor: AppTheme.bgSubtle,
                            ),
                            if (aq.isShowingCachedData)
                              const SourceOriginBadge(
                                label: 'Saved copy',
                                icon: Icons.history_rounded,
                                color: AppTheme.secondaryBlue,
                              ),
                          ],
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      key: const Key('aq_refresh_button'),
                      onPressed: aq.isRefreshing ? null : () => aq.refresh(),
                      icon: aq.isRefreshing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Plain-language source notice
                Container(
                  key: const Key('aq_non_cpcb_disclaimer'),
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.pureWhite,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.lightSkyBlue),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: AppTheme.secondaryBlue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Estimated environmental data from Open-Meteo for Hosur, Tamil Nadu — not readings from physical air-quality sensors. Updated: ${_formatUpdated(aq.lastUpdated)}.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecond,
                            height: 1.38,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (aq.error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.secondaryBlue.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.cloud_off_rounded,
                          size: 18,
                          color: AppTheme.secondaryBlue,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            aq.isShowingCachedData
                                ? 'Showing saved air-quality estimates (connection issue).'
                                : 'Could not load air-quality estimates right now.',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => aq.refresh(),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                if (aq.isLoading && snap == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 64),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else ...[
                  const Text(
                    'AIR MEASUREMENTS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Each air measurement is shown separately with its unit. Missing values appear as "Not available".',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _PollutantGrid(
                    items: [
                      _PollutantCard(
                        key: const Key('pollutant_card_pm25'),
                        symbol: 'PM2.5',
                        name: 'Tiny dust particles',
                        value: snap?.pm25,
                        unit: 'µg/m³',
                        icon: Icons.blur_on_rounded,
                      ),
                      _PollutantCard(
                        key: const Key('pollutant_card_pm10'),
                        symbol: 'PM10',
                        name: 'Larger dust particles',
                        value: snap?.pm10,
                        unit: 'µg/m³',
                        icon: Icons.grain_rounded,
                      ),
                      _PollutantCard(
                        key: const Key('pollutant_card_co'),
                        symbol: 'Carbon Monoxide (CO)',
                        name: 'Exhaust gas',
                        value: snap?.co,
                        unit: 'µg/m³',
                        icon: Icons.co2_rounded,
                      ),
                      _PollutantCard(
                        key: const Key('pollutant_card_no2'),
                        symbol: 'Nitrogen Dioxide (NO₂)',
                        name: 'Traffic & fuel gas',
                        value: snap?.no2,
                        unit: 'µg/m³',
                        icon: Icons.science_outlined,
                      ),
                      _PollutantCard(
                        key: const Key('pollutant_card_so2'),
                        symbol: 'Sulphur Dioxide (SO₂)',
                        name: 'Industrial gas',
                        value: snap?.so2,
                        unit: 'µg/m³',
                        icon: Icons.factory_outlined,
                      ),
                      _PollutantCard(
                        key: const Key('pollutant_card_o3'),
                        symbol: 'Ozone (O₃)',
                        name: 'Ground-level ozone',
                        value: snap?.o3,
                        unit: 'µg/m³',
                        icon: Icons.wb_sunny_outlined,
                      ),
                    ],
                  ),
                  if (hasPm25Series || hasPm10Series || hasAnyPollutantValue) ...[
                    const SizedBox(height: 22),
                    _HourlyPollutantCharts(
                      points: upcoming,
                      showPm25: hasPm25Series,
                      showPm10: hasPm10Series,
                    ),
                  ],
                  if (hasAnyPollutantValue) ...[
                    const SizedBox(height: 16),
                    _PollutantComparisonChart(snapshot: snap),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Source: Open-Meteo.com estimated environmental model data for Hosur, Tamil Nadu (12.735°N, 77.829°E). Separate from your ESP32 hardware sensors.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecond,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PollutantGrid extends StatelessWidget {
  final List<_PollutantCard> items;

  const _PollutantGrid({required this.items});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 780
            ? 3
            : (constraints.maxWidth >= 420 ? 2 : 1);
        const spacing = 12.0;
        final w = (constraints.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children:
              items.map((c) => SizedBox(width: w, child: c)).toList(growable: false),
        );
      },
    );
  }
}

class _PollutantCard extends StatelessWidget {
  final String symbol;
  final String name;
  final double? value;
  final String unit;
  final IconData icon;

  const _PollutantCard({
    super.key,
    required this.symbol,
    required this.name,
    required this.value,
    required this.unit,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final available = value != null && value!.isFinite;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: AppTheme.cardDecoration(),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.bgDeep,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Icon(icon, size: 20, color: AppTheme.primaryDarkBlue),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  symbol,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.textSecond,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  available
                      ? '${value!.toStringAsFixed(1)} $unit'
                      : 'Not available',
                  style: TextStyle(
                    fontSize: available ? 16 : 13,
                    fontWeight: FontWeight.w800,
                    color: available
                        ? AppTheme.primaryDarkBlue
                        : AppTheme.sageGrey,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HourlyPollutantCharts extends StatelessWidget {
  final List<HourlyAirQualityPoint> points;
  final bool showPm25;
  final bool showPm10;

  const _HourlyPollutantCharts({
    required this.points,
    required this.showPm25,
    required this.showPm10,
  });

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      if (showPm25)
        _PollutantTrendChartCard(
          key: const Key('aq_chart_pm25'),
          title: 'Hourly PM2.5 Estimate (µg/m³)',
          points: points,
          valueOf: (p) => p.pm25,
          color: AppTheme.primaryDarkBlue,
        ),
      if (showPm10)
        _PollutantTrendChartCard(
          key: const Key('aq_chart_pm10'),
          title: 'Hourly PM10 Estimate (µg/m³)',
          points: points,
          valueOf: (p) => p.pm10,
          color: AppTheme.secondaryBlue,
        ),
    ];

    if (cards.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900 && cards.length == 2) {
          return Row(
            children: [
              Expanded(child: cards[0]),
              const SizedBox(width: 14),
              Expanded(child: cards[1]),
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              cards[i],
            ],
          ],
        );
      },
    );
  }
}

class _PollutantTrendChartCard extends StatelessWidget {
  final String title;
  final List<HourlyAirQualityPoint> points;
  final double? Function(HourlyAirQualityPoint) valueOf;
  final Color color;

  const _PollutantTrendChartCard({
    super.key,
    required this.title,
    required this.points,
    required this.valueOf,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final spots = <FlSpot>[];
    final vals = <double>[];
    for (var i = 0; i < points.length; i++) {
      final v = valueOf(points[i]);
      if (v != null && v.isFinite) {
        spots.add(FlSpot(i.toDouble(), v));
        vals.add(v);
      }
    }
    if (spots.isEmpty) return const SizedBox.shrink();

    final axis = NiceAxisRange.compute(vals, clampZero: true, targetTicks: 4);

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 175,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: math.max(1, points.length - 1).toDouble(),
                minY: axis.minY,
                maxY: axis.maxY,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: axis.interval,
                  getDrawingHorizontalLine: (_) => const FlLine(
                    color: AppTheme.divider,
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(
                  show: true,
                  border: const Border(
                    left: BorderSide(color: AppTheme.divider),
                    bottom: BorderSide(color: AppTheme.divider),
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 44,
                      interval: axis.interval,
                      getTitlesWidget: (v, meta) {
                        if (NiceAxisRange.shouldSkipEdge(v, meta)) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            NiceAxisRange.formatLabel(v),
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
                      interval: 6,
                      getTitlesWidget: (v, _) {
                        final idx = v.round();
                        if (idx < 0 || idx >= points.length) {
                          return const SizedBox.shrink();
                        }
                        final hh = points[idx]
                            .time
                            .hour
                            .toString()
                            .padLeft(2, '0');
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '$hh:00',
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppTheme.textSecond,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    curveSmoothness: 0.25,
                    preventCurveOverShooting: true,
                    color: color,
                    barWidth: 2.4,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppTheme.daylightBlue.withValues(alpha: 0.35),
                          AppTheme.veryLightSky.withValues(alpha: 0.04),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PollutantComparisonChart extends StatelessWidget {
  final AirQualitySnapshot snapshot;

  const _PollutantComparisonChart({required this.snapshot});

  @override
  Widget build(BuildContext context) {
    final entries = <(String, double)>[
      if (snapshot.pm25 != null && snapshot.pm25!.isFinite)
        ('PM2.5', snapshot.pm25!),
      if (snapshot.pm10 != null && snapshot.pm10!.isFinite)
        ('PM10', snapshot.pm10!),
      if (snapshot.co != null && snapshot.co!.isFinite)
        ('CO÷10', snapshot.co! / 10.0),
      if (snapshot.no2 != null && snapshot.no2!.isFinite)
        ('NO₂', snapshot.no2!),
      if (snapshot.so2 != null && snapshot.so2!.isFinite)
        ('SO₂', snapshot.so2!),
      if (snapshot.o3 != null && snapshot.o3!.isFinite)
        ('O₃', snapshot.o3!),
    ];

    if (entries.isEmpty) return const SizedBox.shrink();

    final axis = NiceAxisRange.compute(
      entries.map((e) => e.$2),
      clampZero: true,
      targetTicks: 4,
    );

    return Container(
      key: const Key('aq_chart_comparison'),
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Side-by-Side Comparison (µg/m³ · CO shown ÷10)',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 205,
            child: BarChart(
              BarChartData(
                minY: axis.minY,
                maxY: axis.maxY,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: axis.interval,
                  getDrawingHorizontalLine: (_) => const FlLine(
                    color: AppTheme.divider,
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(
                  show: true,
                  border: const Border(
                    left: BorderSide(color: AppTheme.divider),
                    bottom: BorderSide(color: AppTheme.divider),
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 44,
                      interval: axis.interval,
                      getTitlesWidget: (v, meta) {
                        if (NiceAxisRange.shouldSkipEdge(v, meta)) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            NiceAxisRange.formatLabel(v),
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
                      reservedSize: 28,
                      getTitlesWidget: (v, _) {
                        final idx = v.round();
                        if (idx < 0 || idx >= entries.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            entries[idx].$1,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textSecond,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < entries.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: entries[i].$2,
                          width: 22,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
                          ),
                          color: entries[i].$1 == 'O₃'
                              ? AppTheme.sunriseYellow
                              : (entries[i].$1.startsWith('PM')
                                  ? AppTheme.primaryDarkBlue
                                  : AppTheme.secondaryBlue),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
