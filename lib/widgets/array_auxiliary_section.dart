import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/sensor_reading.dart';
import 'data_source_widgets.dart';
import 'status_chip.dart';

/// Displays array auxiliary channels:
///   1. Light intensity (W/m²)
///   2. Dust / soiling indication (hardware flag or output-vs-irradiance estimate)
///   3. Battery voltage & charge status
///
/// Missing hardware channels explicitly render `Unavailable` rather than
/// fabricated values.
class ArrayAuxiliarySection extends StatelessWidget {
  final SensorReading? reading;
  final double ratedCapacityKwp;
  final bool isConnected;
  final bool isFreshnessUnverified;
  final bool isSimulated;

  const ArrayAuxiliarySection({
    super.key,
    required this.reading,
    required this.ratedCapacityKwp,
    required this.isConnected,
    this.isFreshnessUnverified = false,
    this.isSimulated = false,
  });

  @override
  Widget build(BuildContext context) {
    final irradiance = reading?.solarIrradianceWm2;
    final rawLight = reading?.lightIntensity;
    final rawDust = reading?.dustLevel;
    final battV = reading?.batteryVoltage;
    final battI = reading?.batteryCurrent;
    final battPct = reading?.batteryPercentage;
    final unverifiedElectrical =
        reading?.hasUnverifiedElectricalUnits ?? false;
    final powerKw = unverifiedElectrical ? null : reading?.effectivePowerKw;

    final hasLight = irradiance != null || rawLight != null;
    final hasDustSensor = rawDust != null;
    final hasBattery = battV != null || battPct != null;

    // Estimated soiling indicator derived strictly from verified power + irradiance.
    double? estSoilingLossPct;
    if (!hasDustSensor &&
        !unverifiedElectrical &&
        irradiance != null &&
        irradiance >= 150 &&
        powerKw != null &&
        ratedCapacityKwp > 0) {
      final expectedKw = ratedCapacityKwp * (irradiance / 1000.0);
      if (expectedKw > 0) {
        estSoilingLossPct =
            ((1.0 - (powerKw / expectedKw)) * 100.0).clamp(0.0, 100.0);
      }
    }

    final String lightValue;
    final String lightCaption;
    if (irradiance != null) {
      lightValue = '${irradiance.toStringAsFixed(0)} W/m²';
      lightCaption =
          irradiance >= 150 ? 'Daylight active' : 'Low light (<150 W/m²)';
    } else if (rawLight != null) {
      lightValue = '${rawLight.toStringAsFixed(0)} lux';
      lightCaption = 'Measured by ESP32 light sensor';
    } else {
      lightValue = 'Unavailable';
      lightCaption = 'No irradiance sensor attached';
    }

    final String dustValue;
    final String dustCaption;
    final bool hasDustValue = hasDustSensor || estSoilingLossPct != null;
    if (hasDustSensor) {
      dustValue = '${rawDust.toStringAsFixed(1)} µg/m³';
      dustCaption = 'Measured by ESP32 dust sensor';
    } else if (estSoilingLossPct != null) {
      dustValue = '${estSoilingLossPct.toStringAsFixed(0)}% est. loss';
      dustCaption = 'Estimated from yield vs irradiance (no dust sensor)';
    } else if (unverifiedElectrical) {
      dustValue = 'Unavailable';
      dustCaption = 'INA226 unit verification pending (no dust sensor)';
    } else {
      dustValue = 'Unavailable';
      dustCaption = 'No dust sensor; needs irradiance & verified power';
    }

    final String batteryValue;
    final String batteryCaption;
    if (hasBattery) {
      final vStr = battV != null ? '${battV.toStringAsFixed(2)} V' : '-- V';
      final pStr = battPct != null ? '${battPct.toStringAsFixed(0)}%' : '--%';
      batteryValue = '$vStr · $pStr';
      if (battPct != null && battPct >= 95) {
        batteryCaption = 'Full';
      } else if (battI != null && battI > 0.1) {
        batteryCaption = 'Charging (${battI.toStringAsFixed(2)} A)';
      } else if (battI != null && battI < -0.1) {
        batteryCaption = 'Discharging (${battI.toStringAsFixed(2)} A)';
      } else {
        batteryCaption = 'Standby';
      }
    } else {
      batteryValue = 'Unavailable';
      batteryCaption = 'No battery sensor attached';
    }

    final hasAny = hasLight || hasBattery || hasDustValue;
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
    } else if (hasAny) {
      badgeLabel = 'Partial';
      badgeType = StatusType.online;
    } else {
      badgeLabel = 'Unavailable';
      badgeType = StatusType.standby;
    }

    return Container(
      key: const Key('array_auxiliary_card'),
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
                  color: AppTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.lightSkyBlue),
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: AppTheme.primaryDarkBlue,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Light, Dust & Battery Diagnostics',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Irradiance, estimated soiling & storage status',
                      style: TextStyle(
                        fontSize: 11,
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
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 560;
              final tiles = [
                _AuxTile(
                  key: const Key('aux_light_tile'),
                  icon: Icons.light_mode_outlined,
                  iconColor: hasLight ? AppTheme.accentAmber : AppTheme.disabled,
                  label: 'LIGHT INTENSITY',
                  value: lightValue,
                  caption: lightCaption,
                  available: hasLight,
                ),
                _AuxTile(
                  key: const Key('aux_dust_tile'),
                  icon: Icons.cleaning_services_outlined,
                  iconColor: hasDustValue
                      ? AppTheme.accentOrange
                      : AppTheme.disabled,
                  label: 'DUST INDICATION',
                  value: dustValue,
                  caption: dustCaption,
                  available: hasDustValue,
                ),
                _AuxTile(
                  key: const Key('aux_battery_tile'),
                  icon: Icons.battery_charging_full_rounded,
                  iconColor:
                      hasBattery ? AppTheme.accentGreen : AppTheme.disabled,
                  label: 'BATTERY STATUS',
                  value: batteryValue,
                  caption: batteryCaption,
                  available: hasBattery,
                ),
              ];
              if (narrow) {
                return Column(
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      tiles[i],
                      if (i < tiles.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      Expanded(child: tiles[i]),
                      if (i < tiles.length - 1) const SizedBox(width: 10),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AuxTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String caption;
  final bool available;

  const _AuxTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.caption,
    required this.available,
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
          Row(
            children: [
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: AppTheme.textSecond,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: available ? 16 : 14,
              fontWeight: available ? FontWeight.w800 : FontWeight.w600,
              color: available ? AppTheme.textPrimary : AppTheme.textSecond,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            caption,
            style: const TextStyle(
              fontSize: 11,
              color: AppTheme.textSecond,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}
