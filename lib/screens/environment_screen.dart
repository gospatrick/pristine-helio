import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/units.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/label_value_row.dart';
import '../widgets/section_header.dart';

class EnvironmentScreen extends StatelessWidget {
  const EnvironmentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final reading = esp32.currentReading;
    final ambientC = reading?.ambientTemperature;
    final humidity = reading?.humidity;
    final panelTempC = reading?.panelTemperature;
    final formattedAmbient = ambientC == null
        ? null
        : formatTemperature(ambientC, metric: settings.useMetricUnits);

    final unavailableLabel = esp32.isConnected ? 'Unavailable' : 'Not connected';

    final storedTemps = esp32.history
        .map((r) => r.ambientTemperature)
        .whereType<double>()
        .toList();
    final storedHumidity = esp32.history
        .map((r) => r.humidity)
        .whereType<double>()
        .toList();

    return Column(
      children: [
        if (esp32.lastError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            color: AppTheme.accentRed.withValues(alpha: 0.1),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: AppTheme.accentRed,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    esp32.lastError!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.accentRed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Environment',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Ambient conditions around your solar installation',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: _GaugeCard(
                        label: 'AMBIENT TEMP',
                        value: ambientC == null
                            ? null
                            : double.tryParse(formattedAmbient!.value) ??
                                ambientC,
                        maxValue: settings.useMetricUnits ? 60 : 140,
                        unit: formattedAmbient?.unit ?? '°C',
                        icon: Icons.thermostat_rounded,
                        color: AppTheme.accentOrange,
                        thresholdLabel: ambientC == null
                            ? unavailableLabel
                            : _tempLabel(ambientC),
                        thresholdColor: ambientC == null
                            ? AppTheme.textSecond
                            : _tempColor(ambientC),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _GaugeCard(
                        label: 'HUMIDITY',
                        value: humidity,
                        maxValue: 100,
                        unit: '%',
                        icon: Icons.water_drop_rounded,
                        color: AppTheme.accentCyan,
                        thresholdLabel: humidity == null
                            ? unavailableLabel
                            : _humidLabel(humidity),
                        thresholdColor: humidity == null
                            ? AppTheme.textSecond
                            : _humidColor(humidity),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const SectionHeader(
                  title: 'Panel Surface Temperature',
                  icon: Icons.solar_power_rounded,
                ),
                _PanelTempCard(
                  panelTempC: panelTempC,
                  useMetricUnits: settings.useMetricUnits,
                ),
                const SizedBox(height: 16),
                const SectionHeader(
                  title: 'Recorded Range',
                  icon: Icons.analytics_rounded,
                ),
                Container(
                  decoration: AppTheme.cardDecoration(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      LabelValueRow(
                        icon: Icons.thermostat_rounded,
                        label: 'Min / Max ambient temp',
                        value: storedTemps.isEmpty
                            ? 'No data'
                            : '${settings.formatTemp(storedTemps.reduce(math.min))} / '
                                '${settings.formatTemp(storedTemps.reduce(math.max))}',
                        valueColor:
                            storedTemps.isEmpty ? AppTheme.textSecond : null,
                      ),
                      LabelValueRow(
                        icon: Icons.water_drop_rounded,
                        label: 'Min / Max humidity',
                        value: storedHumidity.isEmpty
                            ? 'No data'
                            : '${storedHumidity.reduce(math.min).toStringAsFixed(1)}% / '
                                '${storedHumidity.reduce(math.max).toStringAsFixed(1)}%',
                        valueColor:
                            storedHumidity.isEmpty ? AppTheme.textSecond : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const SectionHeader(
                  title: 'Insights',
                  icon: Icons.insights_rounded,
                ),
                if (panelTempC != null)
                  _InsightCard(
                    icon: Icons.thermostat_rounded,
                    color: AppTheme.accentOrange,
                    title: 'Panel surface temperature',
                    body:
                        'Panel surface at ${panelTempC.toStringAsFixed(1)}°C. Above 25°C, silicon module output typically decreases by ~0.4% per °C.',
                  )
                else
                  const _InsightCard(
                    icon: Icons.thermostat_rounded,
                    color: AppTheme.textSecond,
                    title: 'Panel surface sensor unavailable',
                    body:
                        'No panel surface temperature probe is currently connected to the ESP32 node.',
                  ),
                const SizedBox(height: 10),
                if (humidity != null)
                  _InsightCard(
                    icon: Icons.water_drop_rounded,
                    color: AppTheme.accentCyan,
                    title: '${_humidLabel(humidity)} humidity',
                    body:
                        'Live DHT11 relative humidity is ${humidity.toStringAsFixed(1)}%. Sustained humidity above 85% increases condensation and dust adhesion.',
                  )
                else
                  const _InsightCard(
                    icon: Icons.water_drop_rounded,
                    color: AppTheme.textSecond,
                    title: 'Ambient & humidity telemetry offline',
                    body:
                        'Connect to the ESP32 node in Devices to stream live DHT11 temperature and humidity measurements.',
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _tempLabel(double t) {
    if (t < 25) return 'Optimal';
    if (t < 35) return 'Warm';
    return 'High';
  }

  Color _tempColor(double t) {
    if (t < 25) return AppTheme.accentGreen;
    if (t < 35) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  String _humidLabel(double h) {
    if (h < 60) return 'Comfortable';
    if (h < 80) return 'Moderate';
    return 'High';
  }

  Color _humidColor(double h) {
    if (h < 60) return AppTheme.accentGreen;
    if (h < 80) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }
}

class _GaugeCard extends StatelessWidget {
  final String label;
  final double? value;
  final double maxValue;
  final String unit;
  final IconData icon;
  final Color color;
  final String thresholdLabel;
  final Color thresholdColor;

  const _GaugeCard({
    required this.label,
    required this.value,
    required this.maxValue,
    required this.unit,
    required this.icon,
    required this.color,
    required this.thresholdLabel,
    required this.thresholdColor,
  });

  @override
  Widget build(BuildContext context) {
    final v = value;
    final fraction = v == null ? 0.0 : (v / maxValue).clamp(0.0, 1.0);
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecond,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: 100,
            height: 100,
            child: Stack(
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: 9,
                    backgroundColor: AppTheme.divider,
                    valueColor: AlwaysStoppedAnimation(
                      v == null ? AppTheme.disabled : color,
                    ),
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: v == null ? AppTheme.disabled : color,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        v == null ? '—' : v.toStringAsFixed(1),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                          height: 1.0,
                        ),
                      ),
                      Text(
                        v == null ? 'No data' : unit,
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppTheme.textSecond,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: thresholdColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: thresholdColor.withValues(alpha: 0.35)),
            ),
            child: Text(
              thresholdLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: thresholdColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelTempCard extends StatelessWidget {
  final double? panelTempC;
  final bool useMetricUnits;

  const _PanelTempCard({
    required this.panelTempC,
    required this.useMetricUnits,
  });

  @override
  Widget build(BuildContext context) {
    final tempC = panelTempC;
    final formatted = tempC == null
        ? null
        : formatTemperature(tempC, metric: useMetricUnits);
    final fraction = tempC == null ? 0.0 : (tempC / 80).clamp(0.0, 1.0);
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: (tempC == null ? AppTheme.disabled : AppTheme.accentOrange)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              Icons.solar_power_rounded,
              color: tempC == null ? AppTheme.disabled : AppTheme.accentOrange,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Flexible(
                      child: Text(
                        'Panel Surface',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatted == null
                          ? 'Unavailable'
                          : '${formatted.value} ${formatted.unit}',
                      style: TextStyle(
                        fontSize: formatted == null ? 13 : 18,
                        fontWeight: FontWeight.w800,
                        color: formatted == null
                            ? AppTheme.textSecond
                            : AppTheme.accentOrange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 6,
                    backgroundColor: AppTheme.divider,
                    valueColor: AlwaysStoppedAnimation(
                      tempC == null ? AppTheme.disabled : AppTheme.accentOrange,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      useMetricUnits ? '0°C' : '32°F',
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppTheme.textSecond,
                      ),
                    ),
                    Text(
                      useMetricUnits ? '80°C (Max)' : '176°F (Max)',
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InsightCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String body;

  const _InsightCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.45,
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
