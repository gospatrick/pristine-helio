import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/units.dart';
import '../models/daily_readings.dart';
import '../models/sensor_reading.dart';
import '../models/weekly_metric.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/chart_card.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/section_header.dart';
import '../widgets/telemetry_trend_chart.dart';

/// Time-range filter options supported by the Analytics screen.
enum AnalyticsTimeRange {
  oneHour('1 hour', Duration(hours: 1)),
  twentyFourHours('24 hours', Duration(hours: 24)),
  sevenDays('7 days', Duration(days: 7)),
  thirtyDays('30 days', Duration(days: 30));

  final String label;
  final Duration duration;

  const AnalyticsTimeRange(this.label, this.duration);
}

/// Filters stored [readings] using actual [SensorReading.receivedAt] timestamps.
List<SensorReading> filterReadingsByTimeRange(
  List<SensorReading> readings,
  AnalyticsTimeRange range, {
  DateTime? referenceNow,
}) {
  final cutoff = (referenceNow ?? DateTime.now()).subtract(range.duration);
  final filtered = readings
      .where((r) => !r.receivedAt.isBefore(cutoff))
      .toList()
    ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
  return filtered;
}

/// Computes timestamped energy values (Wh) keyed by epoch ms only when either
/// hardware `dailyEnergy` is present or >= 2 valid timestamped power samples exist.
Map<int, double> buildTimestampedEnergySeriesWh(
  List<SensorReading> readings, {
  int maxGapSeconds = 600,
}) {
  final result = <int, double>{};
  final sorted = List<SensorReading>.of(readings)
    ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));

  for (final r in sorted) {
    if (r.dailyEnergy != null) {
      result[r.receivedAt.millisecondsSinceEpoch] = r.dailyEnergy! * 1000.0;
    }
  }
  if (result.isNotEmpty) return result;

  final powerSamples =
      sorted.where((r) => r.effectivePowerWatts != null).toList();
  if (powerSamples.length < 2) return const <int, double>{};

  var cumulativeWh = 0.0;
  var integratedPairs = 0;
  result[powerSamples.first.receivedAt.millisecondsSinceEpoch] = 0.0;
  for (var i = 1; i < powerSamples.length; i++) {
    final prev = powerSamples[i - 1];
    final curr = powerSamples[i];
    final dtSec =
        curr.receivedAt.difference(prev.receivedAt).inMilliseconds / 1000.0;
    if (dtSec > 0 && dtSec <= maxGapSeconds) {
      final avgW =
          (prev.effectivePowerWatts! + curr.effectivePowerWatts!) / 2.0;
      cumulativeWh += avgW * (dtSec / 3600.0);
      integratedPairs++;
    }
    result[curr.receivedAt.millisecondsSinceEpoch] = cumulativeWh;
  }
  return integratedPairs > 0 ? result : const <int, double>{};
}

/// Returns the hour step for X-axis labels on the 24-hour bar chart so labels
/// remain readable without overlapping across screen widths.
int hourlyChartLabelStep(double chartWidth) {
  if (chartWidth < 260) return 6;
  if (chartWidth < 320) return 4;
  return 3;
}

/// Formats an hour (0..23) as a compact 24-hour label such as `00:00` or `03:00`.
String formatHourlyChartLabel(int hour) =>
    '${hour.toString().padLeft(2, '0')}:00';

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  AnalyticsTimeRange _selectedRange = AnalyticsTimeRange.thirtyDays;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final allHistory = esp32.history;
    final filteredHistory =
        filterReadingsByTimeRange(allHistory, _selectedRange);
    final todayReadings = esp32.readingsForDate(DateTime.now());
    final sevenDays = esp32.lastSevenDays();
    final thirtyDays = esp32.lastThirtyDays();

    final tempSamples = filteredHistory
        .map((r) => r.ambientTemperature)
        .whereType<double>()
        .toList();
    final avgTempC = tempSamples.isEmpty
        ? null
        : tempSamples.reduce((a, b) => a + b) / tempSamples.length;
    final avgTempFmt = avgTempC == null
        ? null
        : formatTemperature(avgTempC, metric: settings.useMetricUnits);

    final energySeriesWh = buildTimestampedEnergySeriesWh(filteredHistory);
    final energySummary = SensorReading.computeGeneratedEnergy(
      filteredHistory,
      reportedDailyEnergyKwh: todayReadings
          .map((r) => r.dailyEnergy)
          .whereType<double>()
          .lastOrNull,
    );
    final tempUnit = temperatureUnit(metric: settings.useMetricUnits);
    final showDates =
        _selectedRange == AnalyticsTimeRange.sevenDays ||
        _selectedRange == AnalyticsTimeRange.thirtyDays;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (esp32.isDemoMode) const DemoDataBanner(),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Analytics',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              DataSourceTag(isSimulated: esp32.isDemoMode),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Timestamped environmental & electrical telemetry history',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final range in AnalyticsTimeRange.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: Key('analytics_filter_${range.name}'),
                      label: Text(
                        range.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _selectedRange == range
                              ? Colors.white
                              : AppTheme.textPrimary,
                        ),
                      ),
                      selected: _selectedRange == range,
                      selectedColor: AppTheme.primaryDarkBlue,
                      backgroundColor: AppTheme.bgCard,
                      onSelected: (_) => setState(() => _selectedRange = range),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _SummaryTile(
                value: energySummary == null
                    ? 'No data'
                    : (energySummary.energyWh >= 1000.0 ||
                            energySummary.isHardwareReported
                        ? '${energySummary.energyKwh.toStringAsFixed(2)} kWh'
                        : '${energySummary.energyWh.toStringAsFixed(1)} Wh'),
                label: 'Energy Generated',
                color: energySummary == null
                    ? AppTheme.textSecond
                    : AppTheme.primaryDarkBlue,
              ),
              const SizedBox(width: 10),
              _SummaryTile(
                value: avgTempFmt == null
                    ? 'No data'
                    : '${avgTempFmt.value} ${avgTempFmt.unit}',
                label: 'Mean Ambient Temp',
                color: avgTempFmt == null
                    ? AppTheme.textSecond
                    : AppTheme.accentOrange,
              ),
              const SizedBox(width: 10),
              _SummaryTile(
                key: const Key('analytics_stored_samples_tile'),
                value: '${filteredHistory.length}',
                label: 'Stored Samples',
                color: AppTheme.accentBlue,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            decoration: BoxDecoration(
              color: AppTheme.bgCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.divider),
            ),
            child: TabBar(
              controller: _tabCtrl,
              indicator: BoxDecoration(
                color: AppTheme.primaryDarkBlue,
                borderRadius: BorderRadius.circular(10),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: Colors.white,
              unselectedLabelColor: AppTheme.textSecond,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
              tabs: const [
                Tab(text: 'Daily'),
                Tab(text: 'Weekly'),
                Tab(text: 'Monthly'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 310,
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _HourlyGenerationChart(readings: todayReadings),
                _PeriodGenerationChart(
                  title: 'Weekly Solar Power Average (kW)',
                  days: sevenDays,
                ),
                _PeriodGenerationChart(
                  title: 'Monthly Solar Power Average (kW)',
                  days: thirtyDays,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'Weather & Environmental History',
            icon: Icons.thermostat_rounded,
          ),
          TelemetryTrendChart(
            title: 'Temperature History',
            unit: tempUnit,
            lineColor: AppTheme.accentOrange,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) {
              final t = r.ambientTemperature;
              if (t == null) return null;
              return settings.useMetricUnits ? t : (t * 9.0 / 5.0 + 32.0);
            },
            emptyTitle: 'No temperature history recorded',
            emptyDetail:
                'No stored ESP32 temperature samples exist in the selected ${_selectedRange.label} window.',
          ),
          const SizedBox(height: 12),
          TelemetryTrendChart(
            title: 'Humidity History',
            unit: '%',
            lineColor: AppTheme.accentCyan,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) => r.humidity,
            emptyTitle: 'No humidity history recorded',
            emptyDetail:
                'No stored ESP32 relative humidity samples exist in the selected ${_selectedRange.label} window.',
          ),
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'Solar Electrical History',
            icon: Icons.electric_bolt_rounded,
          ),
          TelemetryTrendChart(
            title: 'Voltage History',
            unit: 'V',
            lineColor: AppTheme.accentBlue,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) =>
                r.hasUnverifiedElectricalUnits ? null : r.panelVoltage,
            emptyTitle: 'No voltage history recorded',
            emptyDetail: filteredHistory.any((r) => r.hasUnverifiedElectricalUnits)
                ? 'INA226 unit verification is pending; unverified readings are withheld from scaled V charts.'
                : 'Voltage history populates once timestamped solar voltage sensor samples are recorded.',
          ),
          const SizedBox(height: 12),
          TelemetryTrendChart(
            title: 'Current History',
            unit: 'A',
            lineColor: AppTheme.accentPurple,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) =>
                r.hasUnverifiedElectricalUnits ? null : r.panelCurrent,
            emptyTitle: 'No current history recorded',
            emptyDetail: filteredHistory.any((r) => r.hasUnverifiedElectricalUnits)
                ? 'INA226 unit verification is pending; unverified readings are withheld from scaled A charts.'
                : 'Current history populates once timestamped solar current sensor samples are recorded.',
          ),
          const SizedBox(height: 12),
          TelemetryTrendChart(
            title: 'Power History (P = V × I)',
            unit: 'W',
            lineColor: AppTheme.primaryDarkBlue,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) => r.effectivePowerWatts,
            emptyTitle: 'No power history recorded',
            emptyDetail:
                'Power history appears once electrical power or paired voltage/current readings are stored.',
          ),
          const SizedBox(height: 12),
          TelemetryTrendChart(
            title: 'Energy Generation History',
            unit: 'Wh',
            lineColor: AppTheme.accentGreen,
            readings: filteredHistory,
            showSubDayDates: showDates,
            valueExtractor: (r) =>
                energySeriesWh[r.receivedAt.millisecondsSinceEpoch],
            emptyTitle: 'No energy generation history available',
            emptyDetail:
                'Requires >= 2 timestamped electrical power samples or a hardware energy counter.',
          ),
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'Historical Sensor Readings',
            icon: Icons.history_rounded,
          ),
          _HistoricalReadingsList(
            readings: filteredHistory,
            useMetricUnits: settings.useMetricUnits,
          ),
        ],
      ),
    );
  }
}

class _HourlyGenerationChart extends StatelessWidget {
  final List<SensorReading> readings;

  const _HourlyGenerationChart({required this.readings});

  @override
  Widget build(BuildContext context) {
    final buckets = List<List<double>>.generate(24, (_) => <double>[]);
    for (final r in readings) {
      final p = r.panelPower;
      if (p != null) {
        buckets[r.receivedAt.hour].add(p);
      }
    }
    final hasPowerData = buckets.any((b) => b.isNotEmpty);

    return ChartCard(
      title: 'Hourly Solar Power (kW)',
      height: 228,
      chart: !hasPowerData
          ? const _EmptyChartNotice(
              message: 'No solar generation history recorded today',
              detail:
                  'Connect a DC solar power sensor to populate hourly generation bars.',
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final step = hourlyChartLabelStep(constraints.maxWidth);
                var maxVal = 1.0;
                final groups = List<BarChartGroupData>.generate(24, (h) {
                  final list = buckets[h];
                  final avg = list.isEmpty
                      ? 0.0
                      : list.reduce((a, b) => a + b) / list.length;
                  if (avg > maxVal) maxVal = avg;
                  return BarChartGroupData(
                    x: h,
                    barRods: [
                      BarChartRodData(
                        toY: avg,
                        color: AppTheme.primaryDarkBlue,
                        width: 7,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ],
                  );
                });

                return BarChart(
                  BarChartData(
                    barGroups: groups,
                    maxY: (maxVal * 1.25).clamp(1.0, 100.0),
                    titlesData: FlTitlesData(
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          getTitlesWidget: (val, meta) {
                            if (val != val.roundToDouble()) {
                              return const SizedBox.shrink();
                            }
                            final h = val.toInt();
                            if (h < 0 || h > 23 || h % step != 0) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                formatHourlyChartLabel(h),
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.textSecond,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 32,
                          getTitlesWidget: (val, meta) => Text(
                            val.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppTheme.textSecond,
                            ),
                          ),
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
                      getDrawingHorizontalLine: (_) => const FlLine(
                        color: AppTheme.divider,
                        strokeWidth: 1,
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                  ),
                );
              },
            ),
    );
  }
}

class _PeriodGenerationChart extends StatelessWidget {
  final String title;
  final List<DailyReadings> days;

  const _PeriodGenerationChart({
    required this.title,
    required this.days,
  });

  @override
  Widget build(BuildContext context) {
    final averages =
        days.map((d) => d.average(WeeklyMetric.solarPower)).toList();
    final valid = averages.whereType<double>().toList();

    return ChartCard(
      title: title,
      height: 228,
      chart: valid.isEmpty
          ? const _EmptyChartNotice(
              message: 'No solar generation records in this period',
              detail:
                  'Historical daily and monthly solar power bars appear once power telemetry is stored.',
            )
          : BarChart(
              BarChartData(
                maxY: (valid.reduce(math.max) * 1.25).clamp(1.0, 100.0),
                barGroups: List<BarChartGroupData>.generate(days.length, (i) {
                  return BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: averages[i] ?? 0,
                        color: AppTheme.primaryDarkBlue,
                        width: days.length > 10 ? 6 : 16,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ],
                  );
                }),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 26,
                      getTitlesWidget: (val, meta) {
                        final i = val.toInt();
                        if (i < 0 || i >= days.length) {
                          return const SizedBox.shrink();
                        }
                        if (days.length > 10 && i % 5 != 0) {
                          return const SizedBox.shrink();
                        }
                        final d = days[i].date;
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${d.day}/${d.month}',
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppTheme.textSecond,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 34,
                      getTitlesWidget: (val, meta) => Text(
                        val.toStringAsFixed(1),
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppTheme.textSecond,
                        ),
                      ),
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

class _HistoricalReadingsList extends StatelessWidget {
  final List<SensorReading> readings;
  final bool useMetricUnits;

  const _HistoricalReadingsList({
    required this.readings,
    required this.useMetricUnits,
  });

  @override
  Widget build(BuildContext context) {
    if (readings.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: AppTheme.cardDecoration(),
        child: const Column(
          children: [
            Icon(Icons.storage_rounded, size: 28, color: AppTheme.disabled),
            SizedBox(height: 8),
            Text(
              'No historical readings stored yet',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Timestamped sensor snapshots are saved automatically when ESP32 readings arrive.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppTheme.textSecond),
            ),
          ],
        ),
      );
    }

    final latest = readings.reversed.take(10).toList();
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          for (var i = 0; i < latest.length; i++) ...[
            _ReadingLogRow(
              reading: latest[i],
              useMetricUnits: useMetricUnits,
            ),
            if (i < latest.length - 1)
              const Divider(height: 14, color: AppTheme.divider),
          ],
        ],
      ),
    );
  }
}

class _ReadingLogRow extends StatelessWidget {
  final SensorReading reading;
  final bool useMetricUnits;

  const _ReadingLogRow({
    required this.reading,
    required this.useMetricUnits,
  });

  @override
  Widget build(BuildContext context) {
    final dt = reading.receivedAt;
    final stamp =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    final temp = reading.ambientTemperature == null
        ? 'Temp: —'
        : () {
            final f = formatTemperature(
              reading.ambientTemperature!,
              metric: useMetricUnits,
            );
            return '${f.value} ${f.unit}';
          }();
    final hum = reading.humidity == null
        ? 'Hum: —'
        : '${reading.humidity!.toStringAsFixed(1)} %';

    return Row(
      children: [
        const Icon(Icons.schedule_rounded, size: 14, color: AppTheme.textSecond),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 2,
            children: [
              Text(
                stamp,
                style: const TextStyle(fontSize: 12, color: AppTheme.textSecond),
              ),
              Text(
                '$temp · $hum',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyChartNotice extends StatelessWidget {
  final String message;
  final String detail;

  const _EmptyChartNotice({required this.message, required this.detail});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.bar_chart_rounded, size: 28, color: AppTheme.disabled),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              color: AppTheme.textSecond,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryTile extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _SummaryTile({
    super.key,
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: AppTheme.cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppTheme.textSecond),
            ),
          ],
        ),
      ),
    );
  }
}
