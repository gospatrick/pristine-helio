import 'package:flutter/material.dart';
import '../core/theme.dart';

/// Metrics that can be shown on the seven-day average chart.
enum WeeklyMetric {
  voltage(
    shortLabel: 'Avg Voltage',
    title: 'Average Voltage',
    unit: 'V',
    decimals: 1,
    icon: Icons.bolt_rounded,
    color: AppTheme.accentBlue,
  ),
  solarPower(
    shortLabel: 'Avg Solar Power',
    title: 'Average Solar Power',
    unit: 'kW',
    decimals: 2,
    icon: Icons.wb_sunny_rounded,
    color: AppTheme.accentSolar,
  ),
  current(
    shortLabel: 'Avg Current',
    title: 'Average Current',
    unit: 'A',
    decimals: 2,
    icon: Icons.electric_meter_rounded,
    color: AppTheme.accentPurple,
  ),
  temperature(
    shortLabel: 'Avg Temperature',
    title: 'Average Ambient Temperature',
    unit: '°C',
    decimals: 1,
    icon: Icons.thermostat_rounded,
    color: AppTheme.accentRed,
  ),
  humidity(
    shortLabel: 'Avg Humidity',
    title: 'Average Humidity',
    unit: '%',
    decimals: 0,
    icon: Icons.water_drop_rounded,
    color: AppTheme.accentCyan,
  );

  const WeeklyMetric({
    required this.shortLabel,
    required this.title,
    required this.unit,
    required this.decimals,
    required this.icon,
    required this.color,
  });

  final String shortLabel;
  final String title;
  final String unit;
  final int decimals;
  final IconData icon;
  final Color color;
}
