import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../providers/esp32_provider.dart';
import '../widgets/battery_status_card.dart';
import '../widgets/label_value_row.dart';
import '../widgets/metric_card.dart';
import '../widgets/section_header.dart';
import '../widgets/status_chip.dart';

class BatteryScreen extends StatelessWidget {
  const BatteryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final reading = esp32.currentReading;

    final voltage = reading?.batteryVoltage;
    final current = reading?.batteryCurrent;
    final pct = reading?.batteryPercentage;
    final hasAnyBatteryTelemetry =
        voltage != null || current != null || pct != null;

    final status = !esp32.hasLiveReading
        ? 'Not connected'
        : (!hasAnyBatteryTelemetry
            ? 'Unavailable'
            : (current != null && current > 0.1
                ? 'Charging'
                : (current != null && current < -0.1
                    ? 'Discharging'
                    : 'Standby')));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text(
                'Battery',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              StatusChip.fromString(status),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Battery storage voltage, current & state-of-charge telemetry',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 20),
          BatteryStatusCard(
            chargePct: pct,
            voltage: voltage,
            status: status,
            currentA: current,
          ),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Battery Readings',
            icon: Icons.battery_charging_full_rounded,
          ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.32,
            children: [
              MetricCard(
                label: 'VOLTAGE',
                value: voltage == null ? 'Unavailable' : voltage.toStringAsFixed(1),
                unit: voltage == null ? '' : 'V',
                icon: Icons.bolt_rounded,
                gradient: AppTheme.greenGradient,
                subtitle: voltage == null ? 'Sensor not connected' : 'Live bus voltage',
              ),
              MetricCard(
                label: 'CHARGE',
                value: pct == null ? 'Unavailable' : pct.toStringAsFixed(0),
                unit: pct == null ? '' : '%',
                icon: Icons.battery_charging_full_rounded,
                gradient: AppTheme.burgundyGradient,
                subtitle: pct == null ? 'Sensor not connected' : 'State of charge',
              ),
              MetricCard(
                label: 'CURRENT',
                value: current == null ? 'Unavailable' : current.toStringAsFixed(1),
                unit: current == null ? '' : 'A',
                icon: Icons.electric_bolt_rounded,
                gradient: AppTheme.blueGradient,
                subtitle: current == null ? 'Sensor not connected' : 'Net battery current',
              ),
              MetricCard(
                label: 'STATUS',
                value: status,
                unit: '',
                icon: Icons.sensors_rounded,
                gradient: AppTheme.purpleGradient,
                subtitle: esp32.isConnected ? 'ESP32 link online' : 'ESP32 offline',
              ),
            ],
          ),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Channel Diagnostics',
            icon: Icons.fact_check_rounded,
          ),
          Container(
            decoration: AppTheme.cardDecoration(),
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                LabelValueRow(
                  icon: Icons.developer_board_rounded,
                  label: 'ESP32 node',
                  value: esp32.connectionLabel,
                ),
                LabelValueRow(
                  icon: Icons.bolt_rounded,
                  label: 'Battery voltage sensor',
                  value: voltage == null ? 'Not connected' : 'Active',
                  valueColor:
                      voltage == null ? AppTheme.textSecond : AppTheme.accentGreen,
                ),
                LabelValueRow(
                  icon: Icons.electric_meter_rounded,
                  label: 'Battery current sensor',
                  value: current == null ? 'Not connected' : 'Active',
                  valueColor:
                      current == null ? AppTheme.textSecond : AppTheme.accentGreen,
                ),
                LabelValueRow(
                  icon: Icons.percent_rounded,
                  label: 'State-of-charge channel',
                  value: pct == null ? 'Not connected' : 'Active',
                  valueColor:
                      pct == null ? AppTheme.textSecond : AppTheme.accentGreen,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
