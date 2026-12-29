import 'package:flutter/material.dart';

/// Widgets the customer can show, hide and reorder on the dashboard.
enum DashboardWidgetType {
  systemOverview(
    'System Status',
    'ESP32 connectivity, last update, sensor availability and cloud sync',
    Icons.hub_rounded,
  ),
  generation(
    'Solar Electrical Performance',
    'Panel voltage, current, calculated power, energy and efficiency status',
    Icons.solar_power_rounded,
  ),
  liveReadings(
    'Live Readings',
    'Grid of selected sensor readings',
    Icons.electric_bolt_rounded,
  ),
  environment(
    'Weather Monitoring',
    'ESP32 DHT11 ambient temperature, humidity and environmental trends',
    Icons.cloud_queue_rounded,
  ),
  battery(
    'Battery Status',
    'Charge level, voltage, current and status',
    Icons.battery_charging_full_rounded,
  ),
  cleaning(
    'Cleaning Recommendation',
    'Maintenance status, sensor faults and cleaning guidance',
    Icons.cleaning_services_rounded,
  ),
  weeklyChart(
    'Seven-Day Averages',
    'Historical daily averages from stored readings',
    Icons.bar_chart_rounded,
  ),
  deviceStatus(
    'Device Monitoring',
    'ESP32 node status, endpoint and active channels',
    Icons.developer_board_rounded,
  );

  const DashboardWidgetType(this.label, this.description, this.icon);

  final String label;
  final String description;
  final IconData icon;
}

/// Individual readings that can appear in the Live Readings grid.
enum LiveMetric {
  solarPower('Solar Power'),
  voltage('Voltage'),
  current('Current'),
  dailyEnergy('Daily Energy'),
  panelTemp('Panel Temperature'),
  ambientTemp('Ambient Temperature'),
  humidity('Humidity');

  const LiveMetric(this.label);

  final String label;
}
