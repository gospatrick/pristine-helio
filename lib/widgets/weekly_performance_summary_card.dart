import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../core/units.dart';
import '../models/daily_readings.dart';
import '../models/sensor_reading.dart';
import '../models/weekly_metric.dart';
import 'data_source_widgets.dart';

/// Weekly performance digest on the Overview screen linking directly to the
/// full Analytics and Maintenance screens.
class WeeklyPerformanceSummaryCard extends StatelessWidget {
  final List<DailyReadings> sevenDays;
  final List<SensorReading> history;
  final DateTime? lastUpdated;
  final bool isFreshnessUnverified;
  final bool isSimulated;
  final bool useMetricUnits;
  final VoidCallback onOpenAnalytics;
  final VoidCallback onOpenMaintenance;

  const WeeklyPerformanceSummaryCard({
    super.key,
    required this.sevenDays,
    required this.history,
    required this.lastUpdated,
    required this.isFreshnessUnverified,
    required this.isSimulated,
    required this.useMetricUnits,
    required this.onOpenAnalytics,
    required this.onOpenMaintenance,
  });

  String _formatUpdated() {
    if (isFreshnessUnverified) return 'Freshness unverified';
    final dt = lastUpdated?.toLocal();
    if (dt == null) return 'No sample recorded';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final activeDays = sevenDays
        .where((d) =>
            d.average(WeeklyMetric.temperature) != null ||
            d.average(WeeklyMetric.voltage) != null ||
            d.average(WeeklyMetric.humidity) != null)
        .length;

    final tempVals = sevenDays
        .map((d) => d.average(WeeklyMetric.temperature))
        .whereType<double>()
        .toList();
    final avgTempC = tempVals.isEmpty
        ? null
        : tempVals.reduce((a, b) => a + b) / tempVals.length;
    final tempFmt = avgTempC == null
        ? null
        : formatTemperature(avgTempC, metric: useMetricUnits);

    final humVals = sevenDays
        .map((d) => d.average(WeeklyMetric.humidity))
        .whereType<double>()
        .toList();
    final avgHum = humVals.isEmpty
        ? null
        : humVals.reduce((a, b) => a + b) / humVals.length;

    final verifiedHistory =
        history.where((r) => !r.hasUnverifiedElectricalUnits).toList();
    final verifiedPowerVals = verifiedHistory
        .map((r) => r.effectivePowerWatts)
        .whereType<double>()
        .toList();
    final avgPowerW = verifiedPowerVals.isEmpty
        ? null
        : verifiedPowerVals.reduce((a, b) => a + b) / verifiedPowerVals.length;

    final hasUnverifiedOnly =
        history.any((r) => r.hasUnverifiedElectricalUnits) &&
            verifiedPowerVals.isEmpty;

    return Container(
      key: const Key('weekly_summary_card'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '7-DAY DIGEST',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Weekly Performance Summary',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
              DataSourceTag(isSimulated: isSimulated),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _DigestPill(
                label: 'Active Days',
                value: '$activeDays / 7',
              ),
              _DigestPill(
                label: 'Stored Samples',
                value: '${history.length}',
              ),
              _DigestPill(
                label: 'Avg Ambient Temp',
                value: tempFmt == null
                    ? 'Unavailable'
                    : '${tempFmt.value} ${tempFmt.unit}',
              ),
              _DigestPill(
                label: 'Avg Humidity',
                value: avgHum == null
                    ? 'Unavailable'
                    : '${avgHum.toStringAsFixed(1)} %',
              ),
              _DigestPill(
                label: 'Avg Output Power',
                value: avgPowerW != null
                    ? '${avgPowerW.toStringAsFixed(0)} W'
                    : (hasUnverifiedOnly
                        ? 'Unit check pending'
                        : 'Unavailable'),
              ),
              _DigestPill(
                label: 'Last Sync',
                value: _formatUpdated(),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                key: const Key('overview_open_analytics_button'),
                onPressed: onOpenAnalytics,
                icon: const Icon(Icons.analytics_outlined, size: 17),
                label: const Text('View Full Analytics'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryDarkBlue,
                  side: const BorderSide(color: AppTheme.primaryDarkBlue),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('overview_open_maintenance_button'),
                onPressed: onOpenMaintenance,
                icon: const Icon(Icons.checklist_rounded, size: 17),
                label: const Text('Maintenance & Log'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.textPrimary,
                  side: const BorderSide(color: AppTheme.divider),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DigestPill extends StatelessWidget {
  final String label;
  final String value;

  const _DigestPill({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 132),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep,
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
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
