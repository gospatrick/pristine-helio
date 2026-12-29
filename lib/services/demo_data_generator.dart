import 'dart:math' as math;

import '../models/sensor_reading.dart';

/// Deterministic generator of *simulated* solar telemetry for Demo Mode.
///
/// Every reading it returns has `isSimulated == true`. The model is a simple,
/// transparent daylight curve:
///
/// * irradiance follows a half-sine between 06:00 and 18:30 local time with a
///   slow cloud factor;
/// * a soiling loss grows linearly over the 7 days before [now] (≈2 % → 16 %),
///   so the demo history shows a gradual output decline that the maintenance
///   rules can later explain;
/// * power = rated kWp × irradiance/1000 × (1 − soiling) × temperature derate.
///
/// It never uses `Random`, so identical inputs give identical readings (stable
/// tests, repeatable demos).
class DemoDataGenerator {
  static const double nominalArrayVoltage = 36.0;
  static const int historyDays = 7;
  static const int historyIntervalMinutes = 10;

  final double ratedCapacityKwp;

  const DemoDataGenerator({this.ratedCapacityKwp = 5.0});

  /// Fraction (0..1) of rated output lost to soiling at [t], relative to [now].
  static double soilingLoss(DateTime t, DateTime now) {
    final ageDays = now.difference(t).inMinutes / (60.0 * 24.0);
    final progress = (1.0 - ageDays / historyDays).clamp(0.0, 1.0);
    return 0.02 + 0.14 * progress;
  }

  static double _noise(DateTime t, int channel) {
    final x = math.sin(t.millisecondsSinceEpoch / 1000.0 * 0.0137 + channel * 12.9898) *
        43758.5453;
    return (x - x.floorToDouble()) * 2.0 - 1.0; // -1..1
  }

  /// Daylight shape 0..1 for local time [t].
  static double daylight(DateTime t) {
    final local = t.toLocal();
    final hour = local.hour + local.minute / 60.0 + local.second / 3600.0;
    const sunrise = 6.0;
    const sunset = 18.5;
    if (hour <= sunrise || hour >= sunset) return 0.0;
    return math.sin(math.pi * (hour - sunrise) / (sunset - sunrise));
  }

  SensorReading generate(DateTime t, {DateTime? now}) {
    final ref = now ?? t;
    final day = daylight(t);
    final dayOfYearSeed = t.toLocal().difference(DateTime(2026)).inDays;
    final cloud = 0.82 +
        0.18 * (0.5 + 0.5 * math.sin(t.millisecondsSinceEpoch / 1000.0 / 900.0 + dayOfYearSeed));
    final irradiance =
        (1000.0 * day * cloud * (1.0 + 0.01 * _noise(t, 1))).clamp(0.0, 1100.0);

    final ambient = 18.0 +
        10.0 * math.sin(math.pi * (t.toLocal().hour + t.toLocal().minute / 60.0 - 9.0) / 12.0) *
            0.5 +
        5.0 * day +
        0.2 * _noise(t, 2);
    final humidity = (68.0 - 22.0 * day + 1.0 * _noise(t, 3)).clamp(20.0, 95.0);
    final panelTemp = ambient + 22.0 * (irradiance / 1000.0) + 0.2 * _noise(t, 4);

    final tempDerate = 1.0 - 0.0040 * math.max(0.0, panelTemp - 25.0);
    final soiling = soilingLoss(t, ref);
    final powerW = irradiance <= 0
        ? 0.0
        : (ratedCapacityKwp * 1000.0 *
                (irradiance / 1000.0) *
                (1.0 - soiling) *
                tempDerate)
            .clamp(0.0, ratedCapacityKwp * 1100.0);

    final voltage = irradiance <= 5
        ? 0.0
        : nominalArrayVoltage * (0.88 + 0.12 * math.pow(day, 0.3)) *
            (1.0 + 0.002 * _noise(t, 5));
    final current = voltage > 0 ? powerW / voltage : 0.0;

    // Simulated battery: charges while the sun is up, discharges at night.
    final batteryPct = (52.0 + 40.0 * day).clamp(0.0, 100.0);
    final batteryVoltage = 11.6 + 2.2 * batteryPct / 100.0;
    final batteryCurrent = irradiance > 5 ? 2.0 + 6.0 * day : -1.5;

    return SensorReading(
      panelVoltage: _round(voltage, 2),
      panelCurrent: _round(current, 2),
      powerWatts: _round(powerW, 1),
      panelTemperature: _round(panelTemp, 1),
      ambientTemperature: _round(ambient, 1),
      humidity: _round(humidity, 1),
      solarIrradianceWm2: _round(irradiance, 0),
      batteryVoltage: _round(batteryVoltage, 2),
      batteryCurrent: _round(batteryCurrent, 2),
      batteryPercentage: _round(batteryPct, 0),
      systemStatus: 'Simulated',
      receivedAt: t,
      isSimulated: true,
    );
  }

  /// [historyDays] days of readings ending at [now], every
  /// [historyIntervalMinutes] minutes, oldest first.
  List<SensorReading> generateHistory(DateTime now) {
    final start = now.subtract(const Duration(days: historyDays));
    final out = <SensorReading>[];
    var t = start;
    while (t.isBefore(now)) {
      out.add(generate(t, now: now));
      t = t.add(const Duration(minutes: historyIntervalMinutes));
    }
    return out;
  }

  static double _round(double v, int digits) {
    final f = math.pow(10, digits).toDouble();
    return (v * f).roundToDouble() / f;
  }
}
