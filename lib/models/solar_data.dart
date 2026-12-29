/// SolarData model — holds a snapshot of solar generation readings.
class SolarData {
  final double powerKw;
  final double voltageV;
  final double currentA;
  final double dailyEnergyKwh;
  final double peakPowerKw;
  final DateTime timestamp;

  const SolarData({
    required this.powerKw,
    required this.voltageV,
    required this.currentA,
    required this.dailyEnergyKwh,
    required this.peakPowerKw,
    required this.timestamp,
  });
}

/// BatteryData model — holds battery status readings.
class BatteryData {
  final double voltageV;
  final double chargePercent;
  final double currentA;
  final String status; // 'Charging' | 'Discharging' | 'Full'

  const BatteryData({
    required this.voltageV,
    required this.chargePercent,
    required this.currentA,
    required this.status,
  });
}

/// EnvironmentData model — ambient and panel temperature, humidity.
class EnvironmentData {
  final double ambientTempC;
  final double panelTempC;
  final double humidityPercent;

  const EnvironmentData({
    required this.ambientTempC,
    required this.panelTempC,
    required this.humidityPercent,
  });

  String get comfortZoneLabel {
    if (ambientTempC < 25) return 'Optimal';
    if (ambientTempC < 35) return 'Warm';
    return 'High Heat';
  }
}
