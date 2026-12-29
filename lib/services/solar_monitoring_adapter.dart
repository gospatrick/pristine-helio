import '../models/sensor_reading.dart';

/// Result produced by [SolarMonitoringAdapter.applyEvent].
class SolarMonitoringParseResult {
  final SensorReading? reading;
  final bool isInitialSnapshot;
  final bool valueChanged;
  final bool hasObservedLiveChange;

  const SolarMonitoringParseResult({
    required this.reading,
    required this.isInitialSnapshot,
    required this.valueChanged,
    required this.hasObservedLiveChange,
  });
}

/// Pure, read-only adapter for the `SolarMonitoring/` RTDB tree:
/// ```text
/// SolarMonitoring/
///   DS18B20/
///     temperature -> panelTemperature (°C)
///   INA226/
///     voltage     -> panelVoltage (exact numeric value, unscaled)
///     current     -> panelCurrent (exact numeric value, negative preserved)
///     power       -> rawPowerValue (exact numeric value, unscaled)
///   SHT31/
///     temperature -> ambientTemperature (°C)
///     humidity    -> humidity (%)
/// ```
class SolarMonitoringAdapter {
  static const double _ds18b20DisconnectC = -127.0;
  static const double _ds18b20ResetC = 85.0;
  static const double _sentinelEpsilon = 0.01;

  final Map<String, dynamic> _ds18b20 = <String, dynamic>{};
  final Map<String, dynamic> _ina226 = <String, dynamic>{};
  final Map<String, dynamic> _sht31 = <String, dynamic>{};

  bool _hasReceivedInitialSnapshot = false;
  bool _hasObservedLiveChange = false;
  _ValidatedValues? _lastValues;

  bool get hasReceivedInitialSnapshot => _hasReceivedInitialSnapshot;
  bool get hasObservedLiveChange => _hasObservedLiveChange;

  void reset() {
    _ds18b20.clear();
    _ina226.clear();
    _sht31.clear();
    _hasReceivedInitialSnapshot = false;
    _hasObservedLiveChange = false;
    _lastValues = null;
  }

  SolarMonitoringParseResult applyEvent({
    required String path,
    required dynamic data,
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) {
    final now = receivedAt ?? DateTime.now();
    var segments = path
        .trim()
        .split('/')
        .where((s) => s.trim().isNotEmpty)
        .map((s) => s.trim())
        .toList();

    if (segments.isNotEmpty &&
        segments.first.toLowerCase() == 'solarmonitoring') {
      segments = segments.sublist(1);
    }

    if (segments.isEmpty) {
      if (data == null) {
        _ds18b20.clear();
        _ina226.clear();
        _sht31.clear();
      } else if (data is Map) {
        final root = _unwrapSolarMonitoringRoot(data);
        _applyGroupMap(root, 'DS18B20', _ds18b20, isPatch: isPatch);
        _applyGroupMap(root, 'INA226', _ina226, isPatch: isPatch);
        _applyGroupMap(root, 'SHT31', _sht31, isPatch: isPatch);
      }
    } else if (segments.length == 1) {
      final groupMap = _resolveGroupMap(segments[0]);
      if (groupMap != null) {
        if (data == null) {
          groupMap.clear();
        } else if (data is Map) {
          _mergeMap(groupMap, data, isPatch: isPatch);
        }
      }
    } else if (segments.length >= 2) {
      final groupMap = _resolveGroupMap(segments[0]);
      final fieldKey = segments[1].toLowerCase();
      if (groupMap != null) {
        if (data == null) {
          groupMap.remove(fieldKey);
        } else {
          groupMap[fieldKey] = data;
        }
      }
    }

    final validated = _validateCurrentState();
    final reading = validated.hasAnyChannel
        ? SensorReading.fromSolarMonitoring(
            ambientTemperature: validated.ambientTemperature,
            humidity: validated.humidity,
            panelTemperature: validated.panelTemperature,
            panelVoltage: validated.panelVoltage,
            panelCurrent: validated.panelCurrent,
            rawPowerValue: validated.rawPowerValue,
            receivedAt: now,
          )
        : null;

    final bool wasInitial;
    final bool changed;

    if (!_hasReceivedInitialSnapshot || isInitial) {
      _hasReceivedInitialSnapshot = true;
      wasInitial = true;
      changed = false;
      _hasObservedLiveChange = false;
      _lastValues = validated;
    } else {
      wasInitial = false;
      changed = _lastValues == null || _lastValues != validated;
      if (changed) {
        _hasObservedLiveChange = true;
        _lastValues = validated;
      }
    }

    return SolarMonitoringParseResult(
      reading: reading,
      isInitialSnapshot: wasInitial,
      valueChanged: changed,
      hasObservedLiveChange: _hasObservedLiveChange,
    );
  }

  Map<dynamic, dynamic> _unwrapSolarMonitoringRoot(Map<dynamic, dynamic> raw) {
    for (final entry in raw.entries) {
      if (entry.key.toString().trim().toLowerCase() == 'solarmonitoring' &&
          entry.value is Map) {
        return entry.value as Map<dynamic, dynamic>;
      }
    }
    return raw;
  }

  void _applyGroupMap(
    Map<dynamic, dynamic> root,
    String expectedKey,
    Map<String, dynamic> target, {
    required bool isPatch,
  }) {
    final targetLower = expectedKey.toLowerCase();
    for (final entry in root.entries) {
      if (entry.key.toString().trim().toLowerCase() == targetLower) {
        final value = entry.value;
        if (value == null) {
          target.clear();
        } else if (value is Map) {
          _mergeMap(target, value, isPatch: isPatch);
        }
        return;
      }
    }
    if (!isPatch) {
      target.clear();
    }
  }

  void _mergeMap(
    Map<String, dynamic> target,
    Map<dynamic, dynamic> incoming, {
    required bool isPatch,
  }) {
    if (!isPatch) {
      target.clear();
    }
    for (final entry in incoming.entries) {
      final key = entry.key.toString().trim().toLowerCase();
      if (entry.value == null) {
        target.remove(key);
      } else {
        target[key] = entry.value;
      }
    }
  }

  Map<String, dynamic>? _resolveGroupMap(String name) {
    switch (name.trim().toLowerCase()) {
      case 'ds18b20':
        return _ds18b20;
      case 'ina226':
        return _ina226;
      case 'sht31':
        return _sht31;
      default:
        return null;
    }
  }

  _ValidatedValues _validateCurrentState() {
    final ambientTemp = _parseFiniteNumber(
      _sht31['temperature'],
      min: -50.0,
      max: 100.0,
    );
    final humidity = _parseFiniteNumber(
      _sht31['humidity'],
      min: 0.0,
      max: 100.0,
    );

    final rawPanelTemp = _parseFiniteNumber(
      _ds18b20['temperature'],
      min: -50.0,
      max: 150.0,
    );
    final panelTemp = _isDs18b20ErrorSentinel(rawPanelTemp)
        ? null
        : rawPanelTemp;

    // INA226 units are pending verification: preserve exact finite numeric
    // values, including negative current readings, without unit conversion.
    final panelVoltage = _parseFiniteNumber(_ina226['voltage']);
    final panelCurrent = _parseFiniteNumber(_ina226['current']);
    final rawPower = _parseFiniteNumber(_ina226['power']);

    return _ValidatedValues(
      ambientTemperature: ambientTemp,
      humidity: humidity,
      panelTemperature: panelTemp,
      panelVoltage: panelVoltage,
      panelCurrent: panelCurrent,
      rawPowerValue: rawPower,
    );
  }

  static bool _isDs18b20ErrorSentinel(double? value) {
    if (value == null) return false;
    return (value - _ds18b20DisconnectC).abs() < _sentinelEpsilon ||
        (value - _ds18b20ResetC).abs() < _sentinelEpsilon;
  }

  static double? _parseFiniteNumber(
    dynamic raw, {
    double? min,
    double? max,
  }) {
    if (raw == null || raw is bool) return null;
    double? value;
    if (raw is num) {
      value = raw.toDouble();
    } else if (raw is String) {
      value = double.tryParse(raw.trim());
    }
    if (value == null || !value.isFinite) return null;
    if (min != null && value < min) return null;
    if (max != null && value > max) return null;
    return value;
  }
}

class _ValidatedValues {
  final double? ambientTemperature;
  final double? humidity;
  final double? panelTemperature;
  final double? panelVoltage;
  final double? panelCurrent;
  final double? rawPowerValue;

  const _ValidatedValues({
    required this.ambientTemperature,
    required this.humidity,
    required this.panelTemperature,
    required this.panelVoltage,
    required this.panelCurrent,
    required this.rawPowerValue,
  });

  bool get hasAnyChannel =>
      ambientTemperature != null ||
      humidity != null ||
      panelTemperature != null ||
      panelVoltage != null ||
      panelCurrent != null ||
      rawPowerValue != null;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _ValidatedValues &&
        other.ambientTemperature == ambientTemperature &&
        other.humidity == humidity &&
        other.panelTemperature == panelTemperature &&
        other.panelVoltage == panelVoltage &&
        other.panelCurrent == panelCurrent &&
        other.rawPowerValue == rawPowerValue;
  }

  @override
  int get hashCode => Object.hash(
        ambientTemperature,
        humidity,
        panelTemperature,
        panelVoltage,
        panelCurrent,
        rawPowerValue,
      );
}
