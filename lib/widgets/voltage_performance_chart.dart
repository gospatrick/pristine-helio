import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../core/chart_axis_helper.dart';
import '../core/solar_standards.dart';
import '../core/theme.dart';
import '../models/sensor_reading.dart';
import 'data_source_widgets.dart';

/// Time period options for the Overview solar voltage graph.
enum VoltageChartPeriod {
  daily,
  weekly,
  monthly,
}

extension VoltageChartPeriodLabel on VoltageChartPeriod {
  String get title {
    switch (this) {
      case VoltageChartPeriod.daily:
        return 'Daily';
      case VoltageChartPeriod.weekly:
        return 'Weekly';
      case VoltageChartPeriod.monthly:
        return 'Monthly';
    }
  }

  Duration get window {
    switch (this) {
      case VoltageChartPeriod.daily:
        return const Duration(hours: 24);
      case VoltageChartPeriod.weekly:
        return const Duration(days: 7);
      case VoltageChartPeriod.monthly:
        return const Duration(days: 30);
    }
  }
}

/// Interactive line chart plotting real timestamped Panel Voltage (V) telemetry
/// over Daily (24h), Weekly (7d), and Monthly (30d) windows.
class VoltagePerformanceChart extends StatefulWidget {
  final List<SensorReading> readings;
  final SensorReading? currentReading;
  final bool isConnected;
  final bool isSimulated;
  final DateTime? referenceNow;

  const VoltagePerformanceChart({
    super.key,
    required this.readings,
    this.currentReading,
    this.isConnected = false,
    this.isSimulated = false,
    this.referenceNow,
  });

  @override
  State<VoltagePerformanceChart> createState() =>
      _VoltagePerformanceChartState();
}

class _VoltagePerformanceChartState extends State<VoltagePerformanceChart> {
  VoltageChartPeriod _period = VoltageChartPeriod.daily;

  List<SensorReading> _filteredReadings(DateTime now) {
    final cutoff = now.subtract(_period.window);
    final combined = <SensorReading>[
      ...widget.readings,
      if (widget.currentReading != null &&
          !widget.readings.any(
            (r) => r.receivedAt == widget.currentReading!.receivedAt,
          ))
        widget.currentReading!,
    ];

    final filtered = combined
        .where((r) => !r.receivedAt.isBefore(cutoff))
        .toList()
      ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    return filtered;
  }

  String _formatAxisTime(DateTime dt) {
    final local = dt.toLocal();
    switch (_period) {
      case VoltageChartPeriod.daily:
        final hh = local.hour.toString().padLeft(2, '0');
        final mm = local.minute.toString().padLeft(2, '0');
        return '$hh:$mm';
      case VoltageChartPeriod.weekly:
        const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
        return '${weekdays[local.weekday - 1]} ${local.day}';
      case VoltageChartPeriod.monthly:
        const months = [
          'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
          'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
        ];
        return '${local.day} ${months[local.month - 1]}';
    }
  }

  String _formatTooltipTime(DateTime dt) {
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
    final now = widget.referenceNow ?? DateTime.now();
    final windowReadings = _filteredReadings(now);
    final hasOnlyUnverifiedElectrical =
        widget.currentReading?.hasUnverifiedElectricalUnits ?? false;
    final verifiedReadings = windowReadings
        .where((r) => !r.hasUnverifiedElectricalUnits)
        .toList(growable: false);
    final voltageReadings = verifiedReadings
        .where((r) => r.panelVoltage != null)
        .toList(growable: false);

    final energySummary = SensorReading.computeGeneratedEnergy(
      verifiedReadings,
      reportedDailyEnergyKwh: _period == VoltageChartPeriod.daily &&
              !(widget.currentReading?.hasUnverifiedElectricalUnits ?? false)
          ? widget.currentReading?.dailyEnergy
          : null,
    );

    double? minV;
    double? maxV;
    double? avgV;
    if (voltageReadings.isNotEmpty) {
      final values = voltageReadings.map((r) => r.panelVoltage!).toList();
      minV = values.reduce((a, b) => a < b ? a : b);
      maxV = values.reduce((a, b) => a > b ? a : b);
      avgV = values.reduce((a, b) => a + b) / values.length;
    }

    return Container(
      key: const Key('solar_voltage_chart_card'),
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'SOLAR PERFORMANCE GRAPH',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Array Output Voltage (V)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    SolarVoltageStandard.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.secondaryBlue,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DataSourceTag(isSimulated: widget.isSimulated),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.divider),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: VoltageChartPeriod.values.map((period) {
                    final selected = _period == period;
                    return InkWell(
                      key: Key('voltage_period_${period.name}'),
                      borderRadius: BorderRadius.circular(7),
                      onTap: () => setState(() => _period = period),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? AppTheme.primaryDarkBlue
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          period.title,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? Colors.white
                                : AppTheme.textSecond,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (voltageReadings.isEmpty)
            Container(
              key: const Key('voltage_chart_empty_state'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
              decoration: BoxDecoration(
                color: AppTheme.bgDeep,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.divider),
              ),
              child: Column(
                children: [
                  const Icon(
                    Icons.show_chart_rounded,
                    size: 30,
                    color: AppTheme.disabled,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    hasOnlyUnverifiedElectrical
                        ? 'Unit verification pending — voltage graph disabled'
                        : 'No ${_period.title.toLowerCase()} voltage telemetry available',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hasOnlyUnverifiedElectrical
                        ? 'INA226 voltage and power units have not yet been verified from hardware firmware. Charts remain disabled to avoid misleading values.'
                        : (widget.isConnected
                            ? 'Waiting for physical voltage samples within this ${_period.title.toLowerCase()} window.'
                            : 'Connect an ESP32 telemetry node with a panel voltage channel to plot historical output.'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecond,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            SizedBox(
              height: 220,
              child: _buildLineChart(voltageReadings),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _StatChip(
                  label: 'Min Voltage',
                  value: '${minV!.toStringAsFixed(2)} V',
                ),
                _StatChip(
                  label: 'Avg Voltage',
                  value: '${avgV!.toStringAsFixed(2)} V',
                ),
                _StatChip(
                  label: 'Max Voltage',
                  value: '${maxV!.toStringAsFixed(2)} V',
                ),
                _StatChip(
                  label: 'Samples',
                  value: '${voltageReadings.length}',
                ),
                if (energySummary != null)
                  _StatChip(
                    label: energySummary.isHardwareReported
                        ? 'Reported Energy'
                        : 'Integrated Energy',
                    value: energySummary.energyWh >= 1000
                        ? '${(energySummary.energyWh / 1000).toStringAsFixed(3)} kWh'
                        : '${energySummary.energyWh.toStringAsFixed(1)} Wh',
                    highlight: true,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Plots measured terminal potential in Volts (V). Voltage reflects array operating potential and is kept separate from energy generation (Wh/kWh).',
            style: TextStyle(
              fontSize: 11,
              color: AppTheme.textSecond,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLineChart(List<SensorReading> points) {
    final spots = points
        .map(
          (r) => FlSpot(
            r.receivedAt.millisecondsSinceEpoch.toDouble(),
            r.panelVoltage!,
          ),
        )
        .toList(growable: false);

    final rawMinX = spots.first.x;
    final rawMaxX = spots.last.x;
    final spanX = rawMaxX - rawMinX;
    final minX = spanX <= 0 ? rawMinX - 1800000 : rawMinX;
    final maxX = spanX <= 0 ? rawMaxX + 1800000 : rawMaxX;

    final values = spots.map((s) => s.y).toList();
    final axis = NiceAxisRange.compute(
      values,
      clampZero: true,
      targetTicks: 4,
      fallbackMax: 20,
      minSpan: 4,
    );
    final showNominalLine =
        SolarVoltageStandard.nominalVoltageV >= axis.minY &&
            SolarVoltageStandard.nominalVoltageV <= axis.maxY;

    return LineChart(
      LineChartData(
        minX: minX,
        maxX: maxX,
        minY: axis.minY,
        maxY: axis.maxY,
        extraLinesData: showNominalLine
            ? ExtraLinesData(
                horizontalLines: [
                  HorizontalLine(
                    y: SolarVoltageStandard.nominalVoltageV,
                    color: AppTheme.secondaryBlue.withValues(alpha: 0.55),
                    strokeWidth: 1.4,
                    dashArray: [6, 4],
                    label: HorizontalLineLabel(
                      show: true,
                      alignment: Alignment.topRight,
                      padding: const EdgeInsets.only(right: 4, bottom: 2),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.secondaryBlue,
                      ),
                      labelResolver: (_) => '12 V ref',
                    ),
                  ),
                ],
              )
            : null,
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
              reservedSize: 48,
              interval: axis.interval,
              getTitlesWidget: (value, meta) {
                if (NiceAxisRange.shouldSkipEdge(value, meta)) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    NiceAxisRange.formatLabel(value, suffix: ' V'),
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
              interval: ((maxX - minX) / 3).clamp(60000.0, double.infinity),
              getTitlesWidget: (value, meta) {
                if (value < minX || value > maxX) {
                  return const SizedBox.shrink();
                }
                final dt = DateTime.fromMillisecondsSinceEpoch(value.round());
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _formatAxisTime(dt),
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecond,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          enabled: true,
          handleBuiltInTouches: true,
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AppTheme.textPrimary,
            tooltipRoundedRadius: 10,
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                final idx = spot.spotIndex;
                final reading =
                    (idx >= 0 && idx < points.length) ? points[idx] : null;
                final ts = reading != null
                    ? _formatTooltipTime(reading.receivedAt)
                    : '';
                final powerW = reading?.effectivePowerWatts;
                final detail = powerW != null
                    ? '\n${powerW.toStringAsFixed(1)} W'
                    : '';
                return LineTooltipItem(
                  '${spot.y.toStringAsFixed(2)} V\n$ts$detail',
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                );
              }).toList();
            },
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: points.length > 2,
            curveSmoothness: 0.22,
            color: AppTheme.primaryDarkBlue,
            barWidth: 2.5,
            isStrokeCapRound: true,
            dotData: FlDotData(
              show: points.length <= 24,
              getDotPainter: (spot, percent, barData, index) =>
                  FlDotCirclePainter(
                radius: 3.8,
                color: AppTheme.sunriseYellow,
                strokeWidth: 1.6,
                strokeColor: AppTheme.primaryDarkBlue,
              ),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppTheme.daylightBlue.withValues(alpha: 0.42),
                  AppTheme.veryLightSky.withValues(alpha: 0.05),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _StatChip({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: highlight ? AppTheme.bgSubtle : AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: highlight ? AppTheme.primaryDarkBlue : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
