import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/daily_readings.dart';
import '../models/sensor_reading.dart';
import '../models/weekly_metric.dart';

/// SensorHistoryStore — persists actual received [SensorReading] samples
/// locally in [SharedPreferences] scoped to a specific [deviceId], and
/// aggregates them for charts & analytics.
///
/// Never combines historical readings from different ESP32 devices and never
/// fabricates or pre-populates historical data.
class SensorHistoryStore {
  static const String legacyStorageKey = 'telemetry.sensorHistory.v1';
  static const String storageKeyPrefix = 'telemetry.sensorHistory.v2.';
  static const int maxStoredSamples = 1200;

  final String deviceId;
  final bool allowLegacyMigration;

  /// When `false` the store is memory-only (Demo Mode). Persistent stores
  /// (the default) refuse simulated readings so demo data can never enter a
  /// real device history.
  final bool persistent;
  final List<SensorReading> _records = <SensorReading>[];

  SensorHistoryStore({
    this.deviceId = 'default',
    this.allowLegacyMigration = false,
    this.persistent = true,
  });

  /// Replaces the in-memory records with [readings] (memory-only stores only).
  void seedInMemory(List<SensorReading> readings) {
    assert(!persistent, 'seedInMemory is only valid for non-persistent stores');
    if (persistent) return;
    _records
      ..clear()
      ..addAll(readings.length > maxStoredSamples
          ? readings.sublist(readings.length - maxStoredSamples)
          : readings);
  }

  String get storageKey => deviceId == 'default'
      ? legacyStorageKey
      : '$storageKeyPrefix$deviceId';

  List<SensorReading> get records => List.unmodifiable(_records);

  Future<void> load() async {
    if (!persistent) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      List<String>? rawList = prefs.getStringList(storageKey);

      // Migrate legacy single-device history into the primary default device once
      if (rawList == null && allowLegacyMigration && deviceId != 'default') {
        final legacyList = prefs.getStringList(legacyStorageKey);
        if (legacyList != null) {
          rawList = legacyList;
          await prefs.setStringList(storageKey, legacyList);
        }
      }

      _records.clear();
      if (rawList == null) return;

      final loaded = <SensorReading>[];
      for (final item in rawList) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is Map<String, dynamic>) {
            loaded.add(SensorReading.fromJson(decoded));
          }
        } catch (_) {
          // Skip corrupted entry without losing valid history.
        }
      }
      loaded.sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
      _records.addAll(
        loaded.length > maxStoredSamples
            ? loaded.sublist(loaded.length - maxStoredSamples)
            : loaded,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SensorHistoryStore($deviceId)] Failed to load history: $e');
      }
    }
  }

  Future<void> append(SensorReading reading) async {
    if (persistent && reading.isSimulated) return;
    _records.add(reading);
    if (_records.length > maxStoredSamples) {
      _records.removeRange(0, _records.length - maxStoredSamples);
    }
    await _persist();
  }

  /// Non-destructively merges cloud historical readings (such as BigQuery rows
  /// returned by Cloud Run) into this device's persisted history, preserving
  /// all existing local records and deduplicating by UTC timestamp.
  Future<int> mergeCloudReadings(List<SensorReading> incoming) async {
    if (incoming.isEmpty || !persistent) return 0;
    final seenTimestamps = _records
        .map((r) => r.receivedAt.millisecondsSinceEpoch)
        .toSet();
    var added = 0;
    for (final sample in incoming) {
      if (sample.isSimulated) continue;
      final ts = sample.receivedAt.millisecondsSinceEpoch;
      if (ts <= 0 || seenTimestamps.contains(ts)) continue;
      seenTimestamps.add(ts);
      _records.add(sample);
      added++;
    }
    if (added == 0) return 0;
    _records.sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    if (_records.length > maxStoredSamples) {
      _records.removeRange(0, _records.length - maxStoredSamples);
    }
    await _persist();
    return added;
  }

  Future<void> clear() async {
    _records.clear();
    if (!persistent) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(storageKey);
      if (allowLegacyMigration) {
        await prefs.remove(legacyStorageKey);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SensorHistoryStore($deviceId)] Failed to clear history: $e');
      }
    }
  }

  Future<void> _persist() async {
    if (!persistent) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = _records.map((r) => jsonEncode(r.toJson())).toList();
      await prefs.setStringList(storageKey, encoded);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SensorHistoryStore($deviceId)] Failed to persist history: $e');
      }
    }
  }

  /// Readings recorded on the same local calendar date as [day].
  List<SensorReading> readingsForDate(DateTime day) {
    return _records
        .where(
          (r) =>
              r.receivedAt.year == day.year &&
              r.receivedAt.month == day.month &&
              r.receivedAt.day == day.day,
        )
        .toList();
  }

  /// Groups stored readings into [days] calendar days ending on [today].
  /// Days with no stored samples contain empty lists (`average` == `null`).
  List<DailyReadings> buildDailyReadings({
    required int days,
    DateTime? today,
  }) {
    final ref = today ?? DateTime.now();
    final endDay = DateTime(ref.year, ref.month, ref.day);

    return List<DailyReadings>.generate(days, (i) {
      final date =
          DateTime(endDay.year, endDay.month, endDay.day - (days - 1 - i));
      final dayRecords = readingsForDate(date);
      return DailyReadings(
        date: date,
        samples: {
          WeeklyMetric.voltage:
              dayRecords.map((r) => r.panelVoltage).toList(),
          WeeklyMetric.solarPower:
              dayRecords.map((r) => r.panelPower).toList(),
          WeeklyMetric.current:
              dayRecords.map((r) => r.panelCurrent).toList(),
          WeeklyMetric.temperature:
              dayRecords.map((r) => r.ambientTemperature).toList(),
          WeeklyMetric.humidity:
              dayRecords.map((r) => r.humidity).toList(),
        },
      );
    });
  }
}
