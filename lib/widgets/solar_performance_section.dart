import 'package:flutter/material.dart';
import '../core/solar_standards.dart';
import '../core/theme.dart';
import '../models/sensor_reading.dart';
import 'data_source_widgets.dart';
import 'status_chip.dart';

/// SolarPerformanceSection — ONE unified Solar Electrical Performance / Solar
/// Efficiency Monitoring card combining Panel Voltage (V), Panel Current (A),
/// and Calculated Solar Power (W = V × I), plus honest irradiance-gated
/// conversion efficiency status, electrical performance bar, and timestamp.
class SolarPerformanceSection extends StatelessWidget {
  final SensorReading? reading;
  final double capacityKwp;
  final bool isConnected;
  final bool isStale;
  final bool isFreshnessUnverified;
  final bool isSimulated;
  final DateTime? lastUpdated;

  const SolarPerformanceSection({
    super.key,
    required this.reading,
    required this.capacityKwp,
    required this.isConnected,
    this.isStale = false,
    this.isFreshnessUnverified = false,
    this.isSimulated = false,
    this.lastUpdated,
  });

  static String _formatTime(DateTime? dt) {
    if (dt == null) return 'No data received yet';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  static String _formatWatts(double pw) =>
      (pw * 10) % 1 == 0 ? pw.toStringAsFixed(1) : pw.toStringAsFixed(2);

  static String _formatRawNumber(double value) {
    if (value == value.truncateToDouble()) {
      return value.toStringAsFixed(1);
    }
    var s = value.toStringAsFixed(6);
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) {
      s = '${s}0';
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final unverifiedElectrical =
        reading?.hasUnverifiedElectricalUnits ?? false;
    final voltage = reading?.panelVoltage;
    final current = reading?.panelCurrent;
    final rawPower = reading?.rawPowerValue;
    final powerW =
        unverifiedElectrical ? null : reading?.effectivePowerWatts;
    final efficiencyPct = unverifiedElectrical
        ? null
        : reading?.calculateConversionEfficiencyPct();
    final hasTrueEfficiency = efficiencyPct != null;

    final hasElectricalSensor = voltage != null ||
        current != null ||
        powerW != null ||
        (unverifiedElectrical && rawPower != null);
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

    final ratedWatts = capacityKwp > 0 ? capacityKwp * 1000.0 : 0.0;
    final performanceFraction =
        (!unverifiedElectrical && powerW != null && ratedWatts > 0)
            ? (powerW / ratedWatts).clamp(0.0, 1.0)
            : 0.0;
    final performancePct =
        (!unverifiedElectrical && powerW != null && ratedWatts > 0)
            ? (performanceFraction * 100).round()
            : null;

    final sensorStatusText = isSimulated
        ? 'Simulated Electrical Telemetry'
        : (isFreshnessUnverified
            ? 'Data available — freshness unverified'
            : (!isConnected
                ? 'Electrical Sensors Offline'
                : (isStale
                    ? 'Stale Heartbeat'
                    : (hasElectricalSensor
                        ? 'Electrical Feed Active'
                        : 'No Voltage / Current Sensor'))));

    return Container(
      key: const Key('solar_efficiency_card'),
      decoration: AppTheme.cardDecoration(
        borderColor: isConnected && hasElectricalSensor
            ? AppTheme.primaryDarkBlue.withValues(alpha: 0.3)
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
                      color: AppTheme.primaryDarkBlue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.primaryDarkBlue.withValues(alpha: 0.2),
                      ),
                    ),
                    child: const Icon(
                      Icons.solar_power_rounded,
                      size: 18,
                      color: AppTheme.primaryDarkBlue,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasTrueEfficiency
                              ? 'Solar Efficiency Monitoring'
                              : 'Solar Electrical Performance',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          isSimulated
                              ? 'Simulated Solar Panel Output'
                              : 'Solar Panel Electrical Sensors',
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

              // Unified 3-metric electrical readout box (V + A + P=V*I)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                decoration: BoxDecoration(
                  color: AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.divider),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _SolarMetricColumn(
                          icon: Icons.bolt_rounded,
                          iconColor: voltage == null
                              ? AppTheme.disabled
                              : AppTheme.accentBlue,
                          label: 'VOLTAGE',
                          value: voltage == null
                              ? 'Unavailable'
                              : (unverifiedElectrical
                                  ? _formatRawNumber(voltage)
                                  : voltage.toStringAsFixed(1)),
                          unit: (voltage == null || unverifiedElectrical)
                              ? ''
                              : ' V',
                          caption: voltage == null
                              ? SolarVoltageStandard.label
                              : (unverifiedElectrical
                                  ? 'Unit verification pending'
                                  : '${SolarVoltageStandard.label} · ${SolarVoltageStandard.statusText(SolarVoltageStandard.compare(voltage))}'),
                          available: voltage != null,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: AppTheme.divider,
                        ),
                      ),
                      Expanded(
                        child: _SolarMetricColumn(
                          icon: Icons.electric_meter_rounded,
                          iconColor: current == null
                              ? AppTheme.disabled
                              : AppTheme.accentPurple,
                          label: 'CURRENT',
                          value: current == null
                              ? 'Unavailable'
                              : (unverifiedElectrical
                                  ? _formatRawNumber(current)
                                  : current.toStringAsFixed(2)),
                          unit: (current == null || unverifiedElectrical)
                              ? ''
                              : ' A',
                          caption: current == null
                              ? 'Missing sensor'
                              : (unverifiedElectrical
                                  ? 'Unit verification pending'
                                  : 'Array load'),
                          available: current != null,
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: AppTheme.divider,
                        ),
                      ),
                      Expanded(
                        child: _SolarMetricColumn(
                          icon: Icons.electric_bolt_rounded,
                          iconColor: (unverifiedElectrical
                                  ? rawPower == null
                                  : powerW == null)
                              ? AppTheme.disabled
                              : AppTheme.primaryDarkBlue,
                          label: unverifiedElectrical ? 'POWER' : 'POWER (P=V×I)',
                          value: unverifiedElectrical
                              ? (rawPower == null
                                  ? 'Unavailable'
                                  : _formatRawNumber(rawPower))
                              : (powerW == null
                                  ? 'Unavailable'
                                  : _formatWatts(powerW)),
                          unit: (unverifiedElectrical || powerW == null)
                              ? ''
                              : ' W',
                          caption: unverifiedElectrical
                              ? (rawPower == null
                                  ? 'Missing sensor'
                                  : 'Unit verification pending')
                              : (powerW == null
                                  ? 'Needs V & I'
                                  : (reading!.isPowerDerivedFromVi
                                      ? 'P = V × I'
                                      : 'Reported W')),
                          available: unverifiedElectrical
                              ? rawPower != null
                              : powerW != null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Electrical performance bar + True Conversion Efficiency status
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Electrical Output Indicator',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          unverifiedElectrical
                              ? 'Unit verification pending'
                              : (performancePct == null
                                  ? 'No active load'
                                  : '$performancePct% of ${capacityKwp.toStringAsFixed(1)} kWp'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: performancePct == null
                                ? AppTheme.textSecond
                                : AppTheme.primaryDarkBlue,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: performanceFraction,
                      minHeight: 7,
                      backgroundColor: AppTheme.bgDeep,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        powerW == null ? AppTheme.divider : AppTheme.primaryDarkBlue,
                      ),
                    ),
                  ),
                ],
              ),
              if (unverifiedElectrical) ...[
                const SizedBox(height: 10),
                Container(
                  key: const Key('electrical_unit_verification_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.accentAmber.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.accentAmber.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 15,
                        color: AppTheme.accentAmber,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Unit verification pending — exact raw INA226 numeric values shown without scaling or calculations.',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Container(
                key: const Key('conversion_efficiency_banner'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: hasTrueEfficiency
                      ? AppTheme.accentGreen.withValues(alpha: 0.08)
                      : AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: hasTrueEfficiency
                        ? AppTheme.accentGreen.withValues(alpha: 0.3)
                        : AppTheme.divider,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      hasTrueEfficiency
                          ? Icons.verified_rounded
                          : Icons.wb_sunny_outlined,
                      size: 16,
                      color: hasTrueEfficiency
                          ? AppTheme.accentGreen
                          : AppTheme.textSecond,
                    ),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        'Conversion Efficiency: ',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecond,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        hasTrueEfficiency
                            ? '${efficiencyPct.toStringAsFixed(1)} % (P_out / (G × A))'
                            : 'Unavailable',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: hasTrueEfficiency
                              ? AppTheme.accentGreen
                              : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!hasTrueEfficiency)
                const Padding(
                  padding: EdgeInsets.only(top: 4, left: 2),
                  child: Text(
                    'Irradiance (W/m²) and calibrated panel area (m²) sensors required.',
                    style: TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecond,
                    ),
                  ),
                ),
              const SizedBox(height: 10),

              // Footer: sensor status + last updated timestamp
              Builder(
                builder: (context) {
                  final Color footerStatusColor;
                  if (hasElectricalSensor && isConnected && !isStale) {
                    footerStatusColor = AppTheme.accentGreen;
                  } else if (hasElectricalSensor && isFreshnessUnverified) {
                    footerStatusColor = AppTheme.accentAmber;
                  } else {
                    footerStatusColor = AppTheme.textSecond;
                  }
                  return Row(
                    children: [
                      Icon(
                        Icons.electrical_services_rounded,
                        size: 14,
                        color: footerStatusColor,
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
                            color: footerStatusColor,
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
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SolarMetricColumn extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String unit;
  final String caption;
  final bool available;

  const _SolarMetricColumn({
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
            Icon(icon, size: 14, color: iconColor),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecond,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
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
                  fontSize: available ? 20 : 12,
                  fontWeight: available ? FontWeight.w800 : FontWeight.w600,
                  color: available ? AppTheme.textPrimary : AppTheme.textSecond,
                ),
              ),
              if (unit.isNotEmpty)
                Text(
                  unit,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecond,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: AppTheme.textSecond,
          ),
        ),
      ],
    );
  }
}
