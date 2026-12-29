import 'weekly_metric.dart';

/// DailyReadings — all raw samples recorded on a single day.
///
/// A `null` sample means the reading is missing (sensor offline, dropped
/// packet, etc.). Missing samples are excluded from averages; they are never
/// treated as zero.
class DailyReadings {
  final DateTime date;
  final Map<WeeklyMetric, List<double?>> samples;

  const DailyReadings({required this.date, required this.samples});

  /// Valid (non-missing, finite) samples for [metric].
  List<double> validSamples(WeeklyMetric metric) => (samples[metric] ?? const <double?>[])
      .whereType<double>()
      .where((v) => v.isFinite)
      .toList();

  /// Number of valid samples recorded for [metric].
  int sampleCount(WeeklyMetric metric) => validSamples(metric).length;

  /// Mean of the valid samples, or `null` if the day has no valid readings.
  double? average(WeeklyMetric metric) {
    final values = validSamples(metric);
    if (values.isEmpty) return null;
    return values.reduce((a, b) => a + b) / values.length;
  }

  /// Mean of the daily averages across [days], skipping days without data.
  /// Returns `null` when no day in the period has valid readings.
  static double? periodAverage(List<DailyReadings> days, WeeklyMetric metric) {
    final averages = days.map((d) => d.average(metric)).whereType<double>().toList();
    if (averages.isEmpty) return null;
    return averages.reduce((a, b) => a + b) / averages.length;
  }
}
