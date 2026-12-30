import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../core/units.dart';
import '../models/sensor_reading.dart';
import 'data_source_widgets.dart';
import 'status_chip.dart';

/// WeatherMonitoringSection — ONE unified Weather Monitoring card displaying
/// local ESP32 DHT11 Ambient Temperature and Relative Humidity side by side,
/// along with sensor status and last updated timestamp.
///
/// Never calls any external weather API and never creates standalone separate
/// temperature/humidity cards on the main dashboard.
class WeatherMonitoringSection extends StatelessWidget {
  final SensorReading? reading;
  final bool useMetricUnits;
  final bool isConnected;
  final bool isStale;
  final bool isFreshnessUnverified;
  final bool isSimulated;
  final String? sensorSourceLabel;
  final DateTime? lastUpdated;

  const WeatherMonitoringSection({
    super.key,
    required this.reading,
    required this.useMetricUnits,
    required this.isConnected,
    this.isStale = false,
    this.isFreshnessUnverified = false,
    this.isSimulated = false,
    this.sensorSourceLabel,
    this.lastUpdated,
  });

  static String _formatTime(DateTime? dt) {
    if (dt == null) return 'No data received yet';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  static String _tempCaption(double c) {
    if (c < 25) return 'Optimal';
    if (c < 35) return 'Warm';
    return 'High';
  }

  static String _humidCaption(double h) {
    if (h < 60) return 'Comfortable';
    if (h < 80) return 'Moderate';
    return 'High';
  }

  @override
  Widget build(BuildContext context) {
    final tempC = reading?.ambientTemperature;
    final hum = reading?.humidity;
    final tempFmt = tempC == null
        ? null
        : formatTemperature(tempC, metric: useMetricUnits);

    final hasEnvSensor = tempC != null || hum != null;
    final String badgeLabel;
    final StatusType badgeType;
    if (isSimulated) {
      badgeLabel = 'Simulated';
      badgeType = StatusType.warning;
    } else if (isFreshnessUnverified) {
      badgeLabel = 'Unverified';
      badgeType = StatusType.warning;
    } else if (!isConnected) {
      badgeLabel = 'Offline';
      badgeType = StatusType.offline;
    } else if (isStale) {
      badgeLabel = 'Stale';
      badgeType = StatusType.warning;
    } else {
      badgeLabel = 'Live';
      badgeType = StatusType.online;
    }

    final resolvedSourceLabel = sensorSourceLabel ??
        reading?.ambientSensorName ??
        (isSimulated
            ? 'Simulated Weather Feed'
            : ((reading?.hasUnverifiedElectricalUnits ?? false)
                ? 'ESP32 SHT31 Sensor'
                : 'ESP32 DHT11 Sensor'));

    final sensorStatusText = isSimulated
        ? 'Simulated Ambient Telemetry'
        : (isFreshnessUnverified
            ? 'Data available — freshness unverified'
            : (!isConnected
                ? 'Sensor Disconnected'
                : (isStale
                    ? 'Stale Heartbeat'
                    : (hasEnvSensor
                        ? (resolvedSourceLabel.contains('SHT31')
                            ? 'SHT31 Active'
                            : 'DHT11 Active')
                        : 'No Env Sensor Data'))));

    return Container(
      key: const Key('weather_monitoring_card'),
      decoration: AppTheme.cardDecoration(
        borderColor: isConnected && hasEnvSensor
            ? AppTheme.accentCyan.withValues(alpha: 0.3)
            : AppTheme.divider,
      ),
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.maxWidth.isFinite || constraints.maxWidth < 40) {
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.lightSkyBlue),
                    ),
                    child: const Icon(
                      Icons.wb_sunny_outlined,
                      size: 18,
                      color: AppTheme.primaryDarkBlue,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Weather Monitoring',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          resolvedSourceLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusChip(label: badgeLabel, type: badgeType),
                ],
              ),
              const SizedBox(height: 8),
              DataSourceTag(isSimulated: isSimulated),
              const SizedBox(height: 12),

              // Unified side-by-side Temperature + Humidity container
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppTheme.bgSubtle.withValues(alpha: 0.7),
                      AppTheme.bgDeep,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.divider),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CombinedMetricColumn(
                          icon: Icons.thermostat_rounded,
                          iconColor: tempC == null
                              ? AppTheme.disabled
                              : AppTheme.accentOrange,
                          label: 'TEMPERATURE',
                          value: tempFmt?.value ?? 'Unavailable',
                          unit: tempFmt == null ? '' : ' ${tempFmt.unit}',
                          caption: tempC == null
                              ? (isConnected ? 'Unavailable' : 'Not connected')
                              : _tempCaption(tempC),
                          available: tempC != null,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: AppTheme.divider,
                        ),
                      ),
                      Expanded(
                        child: _CombinedMetricColumn(
                          icon: Icons.water_drop_rounded,
                          iconColor: hum == null
                              ? AppTheme.disabled
                              : AppTheme.accentCyan,
                          label: 'HUMIDITY',
                          value: hum == null
                              ? 'Unavailable'
                              : hum.toStringAsFixed(1),
                          unit: hum == null ? '' : ' %',
                          caption: hum == null
                              ? (isConnected ? 'Unavailable' : 'Not connected')
                              : _humidCaption(hum),
                          available: hum != null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Footer: sensor status + last updated timestamp
              Row(
                children: [
                  Icon(
                    Icons.sensors_rounded,
                    size: 14,
                    color: hasEnvSensor && isConnected
                        ? AppTheme.accentGreen
                        : AppTheme.textSecond,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      sensorStatusText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: hasEnvSensor && isConnected
                            ? AppTheme.accentGreen
                            : AppTheme.textSecond,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.access_time_rounded,
                    size: 13,
                    color: AppTheme.textSecond,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      isFreshnessUnverified
                          ? 'Freshness unverified'
                          : _formatTime(lastUpdated),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CombinedMetricColumn extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String unit;
  final String caption;
  final bool available;

  const _CombinedMetricColumn({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.unit,
    required this.caption,
    required this.available,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 17, color: iconColor),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecond,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: available ? 24 : 14,
                  fontWeight: available ? FontWeight.w800 : FontWeight.w600,
                  color: available ? AppTheme.textPrimary : AppTheme.textSecond,
                ),
              ),
              if (unit.isNotEmpty)
                Text(
                  unit,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecond,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecond,
          ),
        ),
      ],
    );
  }
}
