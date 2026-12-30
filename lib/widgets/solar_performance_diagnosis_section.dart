import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/solar_diagnosis.dart';
import '../providers/air_quality_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/weather_provider.dart';
import '../services/solar_diagnosis_engine.dart';
import 'data_source_widgets.dart';

enum _DiagnosisChartView {
  daily,
  weekly,
  radiationVsPower,
  cloudVsPower,
  dustVsPower,
}

/// Dedicated dashboard section analysing actual ESP32/Firebase power output
/// against Open-Meteo environmental conditions, identifying plausible causes,
/// and recommending evidence-based maintenance actions.
class SolarPerformanceDiagnosisSection extends StatefulWidget {
  const SolarPerformanceDiagnosisSection({super.key});

  @override
  State<SolarPerformanceDiagnosisSection> createState() =>
      _SolarPerformanceDiagnosisSectionState();
}

class _SolarPerformanceDiagnosisSectionState
    extends State<SolarPerformanceDiagnosisSection> {
  _DiagnosisChartView _chartView = _DiagnosisChartView.daily;

  SourceOriginBadge _badgeFor(EvidenceSourceType source) {
    switch (source) {
      case EvidenceSourceType.liveHardware:
        return SourceOriginBadge.liveHardware();
      case EvidenceSourceType.openMeteoWeather:
        return SourceOriginBadge.weather();
      case EvidenceSourceType.openMeteoAirQuality:
        return SourceOriginBadge.airQuality();
      case EvidenceSourceType.modelEstimate:
        return SourceOriginBadge.modelEstimate();
      case EvidenceSourceType.demoData:
        return SourceOriginBadge.demo();
      case EvidenceSourceType.unavailable:
        return SourceOriginBadge.hardwareUnavailable();
    }
  }

  Color _severityColor(DiagnosisSeverity s) {
    switch (s) {
      case DiagnosisSeverity.high:
        return AppTheme.accentRed;
      case DiagnosisSeverity.medium:
        return const Color(0xFFE67E22);
      case DiagnosisSeverity.low:
        return AppTheme.secondaryBlue;
    }
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final weather = context.watch<WeatherProvider>().snapshot;
    final aq = context.watch<AirQualityProvider>().snapshot;
    final settings = context.watch<SettingsProvider>();
    final session = esp32.selectedSession;

    final report = SolarDiagnosisEngine.analyze(
      currentReading: esp32.currentReading,
      history: esp32.history,
      isEsp32Connected: esp32.isConnected,
      isFreshnessUnverified: session.isFreshnessUnverified,
      isSimulated: esp32.isDemoMode,
      weather: weather,
      airQuality: aq,
      ratedCapacityKwp: settings.capacityKwp,
      maintenanceRecords: settings.maintenanceRecords,
    );

    return Container(
      key: const Key('solar_performance_diagnosis_section'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppTheme.primaryDarkBlue,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.psychology_alt_outlined,
                  color: AppTheme.sunriseYellow,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SOLAR PERFORMANCE DIAGNOSIS',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: AppTheme.primaryDarkBlue,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Evidence-based comparison of hardware output vs Hosur conditions',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (report.isHardwareSimulated)
                SourceOriginBadge.demo()
              else if (report.hardwareAvailable)
                SourceOriginBadge.liveHardware()
              else
                SourceOriginBadge.hardwareUnavailable(),
              SourceOriginBadge.weather(),
              SourceOriginBadge.modelEstimate(),
            ],
          ),
          const SizedBox(height: 14),
          // Summary banner
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.bgDeep,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.lightSkyBlue),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.summaryHeadline,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  report.summaryDetail,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Key metrics grid
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 780
                  ? 4
                  : (constraints.maxWidth >= 420 ? 2 : 1);
              const spacing = 10.0;
              final w =
                  (constraints.maxWidth - spacing * (cols - 1)) / cols;
              final tiles = [
                _DiagMetric(
                  label: 'ACTUAL POWER',
                  value: report.actualPowerW != null
                      ? '${report.actualPowerW!.toStringAsFixed(1)} W'
                      : 'Unavailable',
                  sub: report.isHardwareSimulated
                      ? 'Demo reading'
                      : (report.hasUnverifiedElectricalUnits
                          ? 'Unit verification pending'
                          : 'Hardware sensor'),
                ),
                _DiagMetric(
                  label: 'EST. EXPECTED POWER',
                  value: report.expectedPowerW != null
                      ? '${report.expectedPowerW!.toStringAsFixed(1)} W'
                      : 'Unavailable',
                  sub: 'Model estimate',
                ),
                _DiagMetric(
                  label: 'PERFORMANCE RATIO',
                  value: report.performanceRatioPct != null
                      ? '${report.performanceRatioPct!.toStringAsFixed(0)}%'
                      : 'Unavailable',
                  sub: report.deviationPct != null
                      ? '${report.deviationPct! >= 0 ? '+' : ''}${report.deviationPct!.toStringAsFixed(0)}% vs estimate'
                      : 'Needs power & radiation',
                ),
                _DiagMetric(
                  label: 'SOLAR RADIATION',
                  value: report.solarRadiationWm2 != null
                      ? '${report.solarRadiationWm2!.toStringAsFixed(0)} W/m²'
                      : 'Unavailable',
                  sub: report.radiationIsFromHardware
                      ? 'Hardware sensor'
                      : 'Open-Meteo estimate',
                ),
                _DiagMetric(
                  label: 'CLOUD COVERAGE',
                  value: report.cloudCoverPct != null
                      ? '${report.cloudCoverPct!.toStringAsFixed(0)}%'
                      : 'Unavailable',
                  sub: 'Open-Meteo weather',
                ),
                _DiagMetric(
                  label: 'DUST INDICATION',
                  value: report.dustLevel != null
                      ? report.dustLevel!.toStringAsFixed(0)
                      : 'Unavailable',
                  sub: report.dustStatusLabel,
                ),
                _DiagMetric(
                  label: 'PANEL TEMPERATURE',
                  value: report.panelTemperatureC != null
                      ? '${report.panelTemperatureC!.toStringAsFixed(1)} °C'
                      : 'Unavailable',
                  sub: report.panelTemperatureC != null
                      ? 'Dedicated surface probe'
                      : 'Probe not attached',
                ),
                _DiagMetric(
                  label: 'ENVIRONMENT',
                  value: report.ambientTemperatureC != null
                      ? '${report.ambientTemperatureC!.toStringAsFixed(1)} °C'
                      : 'Unavailable',
                  sub: report.environmentalSummary,
                ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: tiles
                    .map((t) => SizedBox(width: w, child: t))
                    .toList(growable: false),
              );
            },
          ),
          if (report.unknownSpecs.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.veryLightSky,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.divider),
              ),
              child: Text(
                'Unknown system specs (not assumed): ${report.unknownSpecs.join(' · ')}',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecond,
                  height: 1.35,
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          // Contributing factors
          const Text(
            'POSSIBLE CONTRIBUTING FACTORS',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 8),
          if (report.factors.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.bgDeep,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.divider),
              ),
              child: const Text(
                'No significant efficiency-reduction factors identified from currently available readings.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecond),
              ),
            )
          else
            for (final factor in report.factors) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _severityColor(factor.severity).withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _severityColor(factor.severity),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            factor.severity.label,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.pureWhite,
                            ),
                          ),
                        ),
                        Text(
                          factor.title,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        _badgeFor(factor.source),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      factor.evidence,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecond,
                        height: 1.38,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          const SizedBox(height: 14),
          // Maintenance recommendations
          const Text(
            'MAINTENANCE RECOMMENDATIONS',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 8),
          for (final rec in report.recommendations)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.pureWhite,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.lightSkyBlue),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.build_circle_outlined,
                    size: 19,
                    color: AppTheme.primaryDarkBlue,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rec.title,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          rec.description,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecond,
                            height: 1.38,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          // Historical Comparison Charts
          const Text(
            'HISTORICAL PERFORMANCE COMPARISON',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _viewChip(_DiagnosisChartView.daily, 'Daily Trend'),
                _viewChip(_DiagnosisChartView.weekly, 'Weekly Trend'),
                _viewChip(
                  _DiagnosisChartView.radiationVsPower,
                  'Radiation vs Power',
                ),
                _viewChip(_DiagnosisChartView.cloudVsPower, 'Cloud vs Power'),
                _viewChip(_DiagnosisChartView.dustVsPower, 'Dust vs Power'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 200,
            child: _buildComparisonChart(report),
          ),
          if (report.cleaningImpact != null) ...[
            const SizedBox(height: 14),
            _CleaningImpactBanner(impact: report.cleaningImpact!),
          ],
        ],
      ),
    );
  }

  Widget _viewChip(_DiagnosisChartView view, String label) {
    final selected = _chartView == view;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        selectedColor: AppTheme.primaryDarkBlue,
        backgroundColor: AppTheme.bgDeep,
        labelStyle: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: selected ? AppTheme.pureWhite : AppTheme.textSecond,
        ),
        side: BorderSide(
          color: selected ? AppTheme.primaryDarkBlue : AppTheme.divider,
        ),
        onSelected: (_) => setState(() => _chartView = view),
      ),
    );
  }

  Widget _buildComparisonChart(SolarDiagnosisReport report) {
    final pts = _chartView == _DiagnosisChartView.daily
        ? report.dailyPoints
        : report.weeklyPoints;

    if (_chartView == _DiagnosisChartView.dustVsPower) {
      final dustPairs = pts
          .where((p) => p.dustLevel != null && p.actualPowerW != null)
          .toList();
      if (dustPairs.isEmpty) {
        return _chartEmpty(
          'Dust status unavailable — no physical dust-sensor readings paired with verified power output yet.',
        );
      }
      return ScatterChart(
        ScatterChartData(
          scatterSpots: dustPairs
              .map(
                (p) => ScatterSpot(
                  p.dustLevel!,
                  p.actualPowerW!,
                  dotPainter: FlDotCirclePainter(
                    radius: 5,
                    color: AppTheme.primaryDarkBlue,
                  ),
                ),
              )
              .toList(),
          gridData: FlGridData(
            show: true,
            getDrawingHorizontalLine: (_) =>
                const FlLine(color: AppTheme.divider, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
        ),
      );
    }

    if (_chartView == _DiagnosisChartView.radiationVsPower ||
        _chartView == _DiagnosisChartView.cloudVsPower) {
      final isRad = _chartView == _DiagnosisChartView.radiationVsPower;
      final pairs = pts
          .where(
            (p) =>
                p.actualPowerW != null &&
                (isRad ? p.solarRadiationWm2 != null : p.cloudCoverPct != null),
          )
          .toList();
      if (pairs.isEmpty) {
        return _chartEmpty(
          isRad
              ? 'No timestamp-aligned solar radiation & verified power samples available yet.'
              : 'No timestamp-aligned cloud cover & verified power samples available yet.',
        );
      }
      return ScatterChart(
        ScatterChartData(
          scatterSpots: pairs
              .map(
                (p) => ScatterSpot(
                  isRad ? p.solarRadiationWm2! : p.cloudCoverPct!,
                  p.actualPowerW!,
                  dotPainter: FlDotCirclePainter(
                    radius: 5,
                    color: isRad
                        ? AppTheme.sunriseYellow
                        : AppTheme.secondaryBlue,
                    strokeWidth: 1.5,
                    strokeColor: AppTheme.primaryDarkBlue,
                  ),
                ),
              )
              .toList(),
          gridData: FlGridData(
            show: true,
            getDrawingHorizontalLine: (_) =>
                const FlLine(color: AppTheme.divider, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
        ),
      );
    }

    final actualSpots = <FlSpot>[];
    final expectedSpots = <FlSpot>[];
    final allVals = <double>[];
    for (var i = 0; i < pts.length; i++) {
      if (pts[i].actualPowerW != null) {
        actualSpots.add(FlSpot(i.toDouble(), pts[i].actualPowerW!));
        allVals.add(pts[i].actualPowerW!);
      }
      if (pts[i].expectedPowerW != null) {
        expectedSpots.add(FlSpot(i.toDouble(), pts[i].expectedPowerW!));
        allVals.add(pts[i].expectedPowerW!);
      }
    }

    if (actualSpots.isEmpty && expectedSpots.isEmpty) {
      return _chartEmpty(
        'No timestamped power or radiation comparison samples recorded in this period yet.',
      );
    }

    final maxY = allVals.isEmpty
        ? 100.0
        : math.max(20.0, allVals.reduce(math.max) * 1.2);

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: math.max(1, pts.length - 1).toDouble(),
        minY: 0,
        maxY: maxY,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: (maxY / 4).clamp(5, 2000),
          getDrawingHorizontalLine: (_) =>
              const FlLine(color: AppTheme.divider, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 42,
              interval: (maxY / 4).clamp(5, 2000),
              getTitlesWidget: (v, _) => Text(
                '${v.toStringAsFixed(0)}W',
                style: const TextStyle(fontSize: 9.5, color: AppTheme.textSecond),
              ),
            ),
          ),
          bottomTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
        ),
        lineBarsData: [
          if (actualSpots.isNotEmpty)
            LineChartBarData(
              spots: actualSpots,
              isCurved: actualSpots.length > 2,
              color: AppTheme.primaryDarkBlue,
              barWidth: 2.6,
              dotData: FlDotData(show: actualSpots.length <= 20),
            ),
          if (expectedSpots.isNotEmpty)
            LineChartBarData(
              spots: expectedSpots,
              isCurved: expectedSpots.length > 2,
              color: AppTheme.daylightBlue,
              barWidth: 2.0,
              dashArray: const [6, 4],
              dotData: const FlDotData(show: false),
            ),
        ],
      ),
    );
  }

  Widget _chartEmpty(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.textSecond,
            height: 1.4,
          ),
        ),
      ),
    );
  }
}

class _DiagMetric extends StatelessWidget {
  final String label;
  final String value;
  final String sub;

  const _DiagMetric({
    required this.label,
    required this.value,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppTheme.textSecond,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}

class _CleaningImpactBanner extends StatelessWidget {
  final CleaningImpactComparison impact;

  const _CleaningImpactBanner({required this.impact});

  @override
  Widget build(BuildContext context) {
    final pct = impact.changePct;
    final pctLabel = pct == null
        ? ''
        : ' (${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%)';
    return Container(
      key: const Key('cleaning_impact_comparison_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.bgSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.lightSkyBlue),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cleaning_services_outlined,
            size: 18,
            color: AppTheme.primaryDarkBlue,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Before / After Cleaning: ${impact.avgPowerBeforeW.toStringAsFixed(1)} W (${impact.samplesBefore} samples) → ${impact.avgPowerAfterW.toStringAsFixed(1)} W (${impact.samplesAfter} samples)$pctLabel',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
