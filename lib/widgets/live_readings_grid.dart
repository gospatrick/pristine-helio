import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../core/units.dart';
import '../models/dashboard_options.dart';
import '../models/sensor_reading.dart';

/// Display data for a single sensor reading tile.
class ReadingData {
  final String label;
  final String value;
  final String unit;
  final IconData icon;
  final Color color;
  final String subtitle;
  final bool available;

  const ReadingData({
    required this.label,
    required this.value,
    required this.unit,
    required this.icon,
    required this.color,
    required this.subtitle,
    required this.available,
  });
}

/// LiveReadingsGrid — responsive grid of the customer's selected sensor channels.
/// Never substitutes fabricated values: any absent channel renders Unavailable.
class LiveReadingsGrid extends StatelessWidget {
  final List<LiveMetric> metrics;
  final bool useMetricUnits;
  final SensorReading? reading;

  const LiveReadingsGrid({
    super.key,
    required this.metrics,
    this.useMetricUnits = true,
    required this.reading,
  });

  ReadingData _dataFor(LiveMetric m) {
    final data = reading;
    final disconnected = data == null;
    final missingReason = disconnected ? 'Not connected' : 'Unavailable';

    switch (m) {
      case LiveMetric.solarPower:
        final powerW = data?.effectivePowerWatts;
        final powerKw = data?.effectivePowerKw;
        final hasPower = powerW != null || powerKw != null;
        final String formattedPower;
        final String powerUnit;
        if (powerW != null) {
          formattedPower = (powerW * 10) % 1 == 0
              ? powerW.toStringAsFixed(1)
              : powerW.toStringAsFixed(2);
          powerUnit = 'W';
        } else if (powerKw != null) {
          formattedPower = powerKw.toStringAsFixed(2);
          powerUnit = 'kW';
        } else {
          formattedPower = 'Unavailable';
          powerUnit = '';
        }
        return ReadingData(
          label: 'SOLAR POWER',
          value: formattedPower,
          unit: powerUnit,
          icon: Icons.solar_power_rounded,
          color: !hasPower ? AppTheme.disabled : AppTheme.primaryDarkBlue,
          subtitle: !hasPower
              ? missingReason
              : (data!.isPowerDerivedFromVi
                  ? 'Calculated (P = V × I)'
                  : 'Live array output'),
          available: hasPower,
        );
      case LiveMetric.voltage:
        final voltage = data?.panelVoltage;
        return ReadingData(
          label: 'PANEL VOLTAGE',
          value: voltage == null ? 'Unavailable' : voltage.toStringAsFixed(1),
          unit: voltage == null ? '' : 'V',
          icon: Icons.bolt_rounded,
          color: voltage == null ? AppTheme.disabled : AppTheme.accentBlue,
          subtitle: voltage == null ? missingReason : 'DC bus',
          available: voltage != null,
        );
      case LiveMetric.current:
        final current = data?.panelCurrent;
        return ReadingData(
          label: 'PANEL CURRENT',
          value: current == null ? 'Unavailable' : current.toStringAsFixed(2),
          unit: current == null ? '' : 'A',
          icon: Icons.electric_meter_rounded,
          color: current == null ? AppTheme.disabled : AppTheme.accentPurple,
          subtitle: current == null ? missingReason : 'Array current',
          available: current != null,
        );
      case LiveMetric.dailyEnergy:
        final energy = data?.dailyEnergy;
        return ReadingData(
          label: 'DAILY ENERGY',
          value: energy == null ? 'Unavailable' : energy.toStringAsFixed(2),
          unit: energy == null ? '' : 'kWh',
          icon: Icons.today_rounded,
          color: energy == null ? AppTheme.disabled : AppTheme.accentGreen,
          subtitle: energy == null ? missingReason : 'Generated today',
          available: energy != null,
        );
      case LiveMetric.panelTemp:
        final rawPanelTemp = data?.panelTemperature;
        final t = rawPanelTemp == null
            ? null
            : formatTemperature(rawPanelTemp, metric: useMetricUnits);
        return ReadingData(
          label: 'PANEL TEMP',
          value: t?.value ?? 'Unavailable',
          unit: t?.unit ?? '',
          icon: Icons.thermostat_auto_rounded,
          color: t == null ? AppTheme.disabled : AppTheme.accentOrange,
          subtitle: t == null ? missingReason : 'Module surface',
          available: t != null,
        );
      case LiveMetric.ambientTemp:
        final rawAmbient = data?.ambientTemperature;
        final t = rawAmbient == null
            ? null
            : formatTemperature(rawAmbient, metric: useMetricUnits);
        return ReadingData(
          label: 'AMBIENT TEMP',
          value: t?.value ?? 'Unavailable',
          unit: t?.unit ?? '',
          icon: Icons.thermostat_rounded,
          color: t == null ? AppTheme.disabled : AppTheme.accentOrange,
          subtitle: t == null ? missingReason : 'Live DHT11 sensor',
          available: t != null,
        );
      case LiveMetric.humidity:
        final humidity = data?.humidity;
        return ReadingData(
          label: 'HUMIDITY',
          value: humidity == null ? 'Unavailable' : humidity.toStringAsFixed(1),
          unit: humidity == null ? '' : '%',
          icon: Icons.water_drop_rounded,
          color: humidity == null ? AppTheme.disabled : AppTheme.accentCyan,
          subtitle: humidity == null ? missingReason : 'Relative humidity',
          available: humidity != null,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (metrics.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: AppTheme.cardDecoration(),
        child: const Text(
          'No readings selected. Choose channels in Settings › Customize Dashboard.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecond),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 12.0;
        final width = constraints.maxWidth;
        if (!width.isFinite || width <= 0) {
          return const SizedBox.shrink();
        }
        final columns = math.min(
          metrics.length,
          width >= 900 ? 4 : (width >= 560 ? 3 : (width >= 200 ? 2 : 1)),
        );
        final tileWidth = math.max(
          0.0,
          ((width - spacing * (columns - 1)) / columns).floorToDouble(),
        );
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final m in metrics)
              SizedBox(width: tileWidth, child: ReadingTile(data: _dataFor(m))),
          ],
        );
      },
    );
  }
}

/// ReadingTile — compact industrial card showing one reading channel.
class ReadingTile extends StatelessWidget {
  final ReadingData data;

  const ReadingTile({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: data.available
                      ? data.color.withValues(alpha: 0.12)
                      : AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(data.icon, size: 16, color: data.color),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecond,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  data.value,
                  style: TextStyle(
                    fontSize: data.available ? 24 : 15,
                    fontWeight:
                        data.available ? FontWeight.w800 : FontWeight.w600,
                    color: data.available
                        ? AppTheme.textPrimary
                        : AppTheme.textSecond,
                    height: 1.0,
                  ),
                ),
                if (data.unit.isNotEmpty)
                  Text(
                    ' ${data.unit}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecond,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            data.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: data.available ? data.color : AppTheme.textSecond,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
