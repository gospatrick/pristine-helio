/// SensorReading — validated telemetry snapshot received from the ESP32 node.
///
/// Supports both full solar/battery payloads and partial sensor payloads
/// (such as Stage 1 DHT11 `{"temperature": 28.2, "humidity": 63.0}`).
/// Unconnected hardware channels remain `null` — fabricated values are never
/// substituted.
class EnergyGenerationSummary {
  final double energyWh;
  final int samplePairs;
  final bool isHardwareReported;

  const EnergyGenerationSummary({
    required this.energyWh,
    required this.samplePairs,
    this.isHardwareReported = false,
  });

  double get energyKwh => energyWh / 1000.0;
}

class SensorReading {
  final double? panelVoltage;
  final double? panelCurrent;
  final double? panelPower;
  /// Raw solar power in Watts (`W`) when received from Firebase `/solar_system/live_data` (`power_w`).
  final double? powerWatts;
  /// Raw unscaled electrical power value received from `INA226/power` when units are unverified.
  final double? rawPowerValue;
  /// True when electrical channels come from an unverified unit source (e.g. `INA226` pending firmware check).
  final bool hasUnverifiedElectricalUnits;
  final double? dailyEnergy;
  final double? batteryVoltage;
  final double? batteryCurrent;
  final double? batteryPercentage;
  final double? panelTemperature;
  final double? ambientTemperature;
  final double? humidity;
  /// Calibrated solar irradiance in W/m² (null unless an irradiance sensor is connected).
  final double? solarIrradianceWm2;
  /// Effective calibrated solar panel aperture area in m² (null unless configured/provided).
  final double? panelAreaM2;
  /// System status string when received from Firebase `/solar_system/live_data` (`status`).
  final String? systemStatus;
  final DateTime receivedAt;
  /// True only for Demo Mode readings produced by `DemoDataGenerator`. Real
  /// hardware parsers never set this, and persistent history stores reject it.
  final bool isSimulated;

  static const int totalSupportedChannels = 10;

  const SensorReading({
    this.panelVoltage,
    this.panelCurrent,
    this.panelPower,
    this.powerWatts,
    this.rawPowerValue,
    this.hasUnverifiedElectricalUnits = false,
    this.dailyEnergy,
    this.batteryVoltage,
    this.batteryCurrent,
    this.batteryPercentage,
    this.panelTemperature,
    this.ambientTemperature,
    this.humidity,
    this.solarIrradianceWm2,
    this.panelAreaM2,
    this.systemStatus,
    required this.receivedAt,
    this.isSimulated = false,
  });

  factory SensorReading.fromSolarMonitoring({
    double? ambientTemperature,
    double? humidity,
    double? panelTemperature,
    double? panelVoltage,
    double? panelCurrent,
    double? rawPowerValue,
    required DateTime receivedAt,
  }) {
    return SensorReading(
      panelVoltage: panelVoltage,
      panelCurrent: panelCurrent,
      panelPower: null,
      powerWatts: null,
      rawPowerValue: rawPowerValue,
      hasUnverifiedElectricalUnits: true,
      panelTemperature: panelTemperature,
      ambientTemperature: ambientTemperature,
      humidity: humidity,
      receivedAt: receivedAt,
    );
  }

  /// Convenience getters matching Firebase `/solar_system/live_data` field names.
  double? get voltageV => panelVoltage;
  double? get currentA => panelCurrent;
  double? get powerW => powerWatts;

  /// Electrical power calculated strictly from measured voltage & current: `P = V × I`.
  /// Returns `null` if either voltage or current is missing, or when electrical units are unverified.
  double? get calculatedPowerFromVi =>
      (!hasUnverifiedElectricalUnits &&
              panelVoltage != null &&
              panelCurrent != null)
          ? panelVoltage! * panelCurrent!
          : null;

  /// Whether electrical power had to be derived from `P = V × I` (vs directly reported).
  bool get isPowerDerivedFromVi =>
      !hasUnverifiedElectricalUnits &&
      powerWatts == null &&
      panelPower == null &&
      calculatedPowerFromVi != null;

  /// Effective electrical power in Watts (`W`): uses reported `power_w`,
  /// reported `panel_power` (kW -> W), or `P = V × I`. Returns `null` when units are unverified.
  double? get effectivePowerWatts => hasUnverifiedElectricalUnits
      ? null
      : (powerWatts ??
          (panelPower != null ? panelPower! * 1000.0 : calculatedPowerFromVi));

  /// Effective electrical power in Kilowatts (`kW`). Returns `null` when units are unverified.
  double? get effectivePowerKw => hasUnverifiedElectricalUnits
      ? null
      : (panelPower ??
          (effectivePowerWatts != null ? effectivePowerWatts! / 1000.0 : null));

  /// True solar panel conversion efficiency (`%`):
  /// `Efficiency (%) = (Electrical Output Power / (Irradiance × Panel Area)) × 100`.
  ///
  /// Strictly returns `null` when irradiance (`W/m²`), panel area (`m²`), or
  /// electrical power (`W`) is missing or non-positive — never derived from V/I alone.
  double? calculateConversionEfficiencyPct({double? overridePanelAreaM2}) {
    final power = effectivePowerWatts;
    final irradiance = solarIrradianceWm2;
    final area = panelAreaM2 ?? overridePanelAreaM2;
    if (power == null ||
        irradiance == null ||
        area == null ||
        irradiance <= 0 ||
        area <= 0) {
      return null;
    }
    final solarInputWatts = irradiance * area;
    if (solarInputWatts <= 0) return null;
    return (power / solarInputWatts) * 100.0;
  }

  /// Integrates genuine energy generated (`Wh`) from consecutive timestamped
  /// power readings using trapezoidal integration over continuous sampling gaps
  /// (`<= maxGapSeconds`), or falls back to hardware-reported `dailyEnergy`.
  /// Returns `null` if fewer than 2 valid timestamped power samples exist.
  static EnergyGenerationSummary? computeGeneratedEnergy(
    List<SensorReading> readings, {
    int maxGapSeconds = 600,
    double? reportedDailyEnergyKwh,
  }) {
    final validPower = readings
        .where((r) => r.effectivePowerWatts != null)
        .toList()
      ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));

    if (validPower.length >= 2) {
      var totalWh = 0.0;
      var pairs = 0;
      for (var i = 1; i < validPower.length; i++) {
        final prev = validPower[i - 1];
        final curr = validPower[i];
        final dtSec =
            curr.receivedAt.difference(prev.receivedAt).inMilliseconds / 1000.0;
        if (dtSec > 0 && dtSec <= maxGapSeconds) {
          final avgW =
              (prev.effectivePowerWatts! + curr.effectivePowerWatts!) / 2.0;
          totalWh += avgW * (dtSec / 3600.0);
          pairs++;
        }
      }
      if (pairs > 0) {
        return EnergyGenerationSummary(energyWh: totalWh, samplePairs: pairs);
      }
    }

    if (reportedDailyEnergyKwh != null) {
      return EnergyGenerationSummary(
        energyWh: reportedDailyEnergyKwh * 1000.0,
        samplePairs: 0,
        isHardwareReported: true,
      );
    }
    return null;
  }

  /// Number of sensor channels actually present in this reading.
  int get activeChannelCount => [
        panelVoltage,
        panelCurrent,
        hasUnverifiedElectricalUnits ? rawPowerValue : effectivePowerKw,
        dailyEnergy,
        batteryVoltage,
        batteryCurrent,
        batteryPercentage,
        panelTemperature,
        ambientTemperature,
        humidity,
      ].whereType<double>().length;

  /// Null-safe parser for Firebase Realtime Database `/solar_system/live_data`:
  /// ```
  /// solar_system
  /// └── live_data
  ///     ├── current_a
  ///     ├── power_w
  ///     ├── status
  ///     └── voltage_v
  /// ```
  /// Handles null values, integers, doubles, and numeric strings gracefully
  /// without throwing when individual fields are null or omitted.
  factory SensorReading.fromFirebaseLiveData(
    Map<dynamic, dynamic> rawMap, {
    DateTime? receivedAt,
  }) {
    final voltageV = _safeNumber(rawMap['voltage_v'] ?? rawMap['panel_voltage'], min: 0);
    final currentA = _safeNumber(rawMap['current_a'] ?? rawMap['panel_current'], min: 0);
    final powerW = _safeNumber(rawMap['power_w'], min: 0);
    final legacyPanelPower = _safeNumber(rawMap['panel_power'], min: 0);
    final panelPowerKw = legacyPanelPower ??
        (powerW != null ? powerW / 1000.0 : null);
    final ambientTemp = _safeNumber(
      rawMap['ambient_temperature'] ?? rawMap['temperature'],
      min: -50,
      max: 100,
    );
    final humidity = _safeNumber(rawMap['humidity'], min: 0, max: 100);
    final panelTemp = _safeNumber(rawMap['panel_temperature'], min: -50, max: 150);
    final dailyEnergy = _safeNumber(rawMap['daily_energy'], min: 0);
    final batteryVoltage = _safeNumber(rawMap['battery_voltage'], min: 0);
    final batteryCurrent = _safeNumber(rawMap['battery_current'], min: -500, max: 500);
    final batteryPct = _safeNumber(rawMap['battery_percentage'], min: 0, max: 100);
    final irradiance = _safeNumber(
      rawMap['irradiance_wm2'] ?? rawMap['solar_irradiance'],
      min: 0,
      max: 2500,
    );
    final panelArea = _safeNumber(rawMap['panel_area_m2'], min: 0, max: 10000);

    String? statusStr;
    final rawStatus = rawMap['status'];
    if (rawStatus != null) {
      final trimmed = rawStatus.toString().trim();
      if (trimmed.isNotEmpty) {
        statusStr = trimmed;
      }
    }

    DateTime timestamp = receivedAt ?? DateTime.now();
    final rawTs = rawMap['received_at'] ?? rawMap['timestamp'];
    if (receivedAt == null && rawTs is String) {
      final parsedTs = DateTime.tryParse(rawTs);
      if (parsedTs != null) {
        timestamp = parsedTs;
      }
    }

    return SensorReading(
      panelVoltage: voltageV,
      panelCurrent: currentA,
      panelPower: panelPowerKw,
      powerWatts: powerW,
      dailyEnergy: dailyEnergy,
      batteryVoltage: batteryVoltage,
      batteryCurrent: batteryCurrent,
      batteryPercentage: batteryPct,
      panelTemperature: panelTemp,
      ambientTemperature: ambientTemp,
      humidity: humidity,
      solarIrradianceWm2: irradiance,
      panelAreaM2: panelArea,
      systemStatus: statusStr,
      receivedAt: timestamp,
    );
  }

  /// Parses and validates an ESP32 JSON payload (or persisted history entry).
  ///
  /// Maps `temperature` or `ambient_temperature` → [ambientTemperature],
  /// `humidity` → [humidity], and also supports Firebase `/solar_system/live_data`
  /// keys (`voltage_v`, `current_a`, `power_w`, `status`).
  /// Throws [FormatException] when any provided field is non-numeric or out of
  /// range, or when no recognized sensor field exists.
  factory SensorReading.fromJson(
    Map<String, dynamic> json, {
    DateTime? receivedAt,
  }) {
    final unverifiedElectrical = json['unverified_electrical_units'] == true;
    final voltageKey =
        json.containsKey('panel_voltage') ? 'panel_voltage' : 'voltage_v';
    final currentKey =
        json.containsKey('panel_current') ? 'panel_current' : 'current_a';

    final panelVoltage = _optionalDouble(
      json,
      voltageKey,
      min: unverifiedElectrical ? null : 0,
    );
    final panelCurrent = _optionalDouble(
      json,
      currentKey,
      min: unverifiedElectrical ? null : 0,
    );
    final rawPowerValue = _optionalDouble(json, 'raw_power_value');
    final powerWatts = unverifiedElectrical
        ? null
        : _optionalDouble(json, 'power_w', min: 0);
    final rawPanelPower = unverifiedElectrical
        ? null
        : _optionalDouble(json, 'panel_power', min: 0);
    final panelPower = rawPanelPower != null
        ? rawPanelPower *
            _unitFactor(json, 'power_unit', const {'kw': 1.0, 'w': 0.001})
        : (powerWatts != null ? powerWatts / 1000.0 : null);
    final rawDailyEnergy = _optionalDouble(json, 'daily_energy', min: 0);
    final dailyEnergy = rawDailyEnergy == null
        ? null
        : rawDailyEnergy *
            _unitFactor(json, 'energy_unit', const {'kwh': 1.0, 'wh': 0.001});
    final batteryVoltage = _optionalDouble(json, 'battery_voltage', min: 0);
    final batteryCurrent = _optionalDouble(
      json,
      'battery_current',
      min: -500,
      max: 500,
    );
    final batteryPercentage = _optionalDouble(
      json,
      'battery_percentage',
      min: 0,
      max: 100,
    );
    final panelTemperature = _optionalDouble(
      json,
      'panel_temperature',
      min: -50,
      max: 150,
    );

    final ambientKey = json.containsKey('ambient_temperature')
        ? 'ambient_temperature'
        : 'temperature';
    final ambientTemperature = _optionalDouble(
      json,
      ambientKey,
      min: -50,
      max: 100,
    );
    final humidity = _optionalDouble(json, 'humidity', min: 0, max: 100);
    final irradianceKey = json.containsKey('irradiance_wm2')
        ? 'irradiance_wm2'
        : 'solar_irradiance';
    final solarIrradianceWm2 = _optionalDouble(
      json,
      irradianceKey,
      min: 0,
      max: 2500,
    );
    final panelAreaM2 = _optionalDouble(
      json,
      'panel_area_m2',
      min: 0,
      max: 10000,
    );

    String? systemStatus;
    final rawStatus = json['status'];
    if (rawStatus is String && rawStatus.trim().isNotEmpty) {
      systemStatus = rawStatus.trim();
    }

    final hasAnyReading = [
      panelVoltage,
      panelCurrent,
      panelPower,
      powerWatts,
      rawPowerValue,
      dailyEnergy,
      batteryVoltage,
      batteryCurrent,
      batteryPercentage,
      panelTemperature,
      ambientTemperature,
      humidity,
    ].any((v) => v != null);

    if (!hasAnyReading) {
      throw const FormatException(
        'ESP32 JSON payload contains no valid sensor readings.',
      );
    }

    DateTime timestamp = receivedAt ?? DateTime.now();
    final rawTs = json['received_at'];
    if (receivedAt == null && rawTs is String) {
      final parsedTs = DateTime.tryParse(rawTs);
      if (parsedTs != null) {
        timestamp = parsedTs;
      }
    }

    return SensorReading(
      panelVoltage: panelVoltage,
      panelCurrent: panelCurrent,
      panelPower: panelPower,
      powerWatts: powerWatts,
      rawPowerValue: rawPowerValue,
      hasUnverifiedElectricalUnits: unverifiedElectrical,
      dailyEnergy: dailyEnergy,
      batteryVoltage: batteryVoltage,
      batteryCurrent: batteryCurrent,
      batteryPercentage: batteryPercentage,
      panelTemperature: panelTemperature,
      ambientTemperature: ambientTemperature,
      humidity: humidity,
      solarIrradianceWm2: solarIrradianceWm2,
      panelAreaM2: panelAreaM2,
      systemStatus: systemStatus,
      receivedAt: timestamp,
      isSimulated: json['is_simulated'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        if (isSimulated) 'is_simulated': true,
        if (panelVoltage != null) 'panel_voltage': panelVoltage,
        if (panelCurrent != null) 'panel_current': panelCurrent,
        if (powerWatts != null) 'power_w': powerWatts,
        if (rawPowerValue != null) 'raw_power_value': rawPowerValue,
        if (hasUnverifiedElectricalUnits) 'unverified_electrical_units': true,
        if (panelPower != null) ...{
          'panel_power': panelPower,
          'power_unit': 'kW',
        },
        if (dailyEnergy != null) ...{
          'daily_energy': dailyEnergy,
          'energy_unit': 'kWh',
        },
        if (batteryVoltage != null) 'battery_voltage': batteryVoltage,
        if (batteryCurrent != null) 'battery_current': batteryCurrent,
        if (batteryPercentage != null) 'battery_percentage': batteryPercentage,
        if (panelTemperature != null) 'panel_temperature': panelTemperature,
        if (ambientTemperature != null)
          'ambient_temperature': ambientTemperature,
        if (humidity != null) 'humidity': humidity,
        if (solarIrradianceWm2 != null) 'irradiance_wm2': solarIrradianceWm2,
        if (panelAreaM2 != null) 'panel_area_m2': panelAreaM2,
        if (systemStatus != null) 'status': systemStatus,
        'received_at': receivedAt.toIso8601String(),
      };

  static double? _safeNumber(
    dynamic raw, {
    double? min,
    double? max,
  }) {
    if (raw == null) return null;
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

  static double _unitFactor(
    Map<String, dynamic> json,
    String key,
    Map<String, double> factors,
  ) {
    final raw = json[key];
    if (raw == null) return 1.0;
    final factor = raw is String ? factors[raw.trim().toLowerCase()] : null;
    if (factor == null) {
      throw FormatException(
        'Sensor field "$key" must be one of: ${factors.keys.join(', ')} (got "$raw").',
      );
    }
    return factor;
  }

  static double? _optionalDouble(
    Map<String, dynamic> json,
    String key, {
    double? min,
    double? max,
  }) {
    if (!json.containsKey(key) || json[key] == null) {
      return null;
    }
    final raw = json[key];
    if (raw is! num) {
      throw FormatException('Sensor field "$key" must be numeric.');
    }
    final value = raw.toDouble();
    if (!value.isFinite) {
      throw FormatException('Sensor field "$key" must be finite.');
    }
    if (min != null && value < min) {
      throw FormatException('Sensor field "$key" ($value) must be >= $min.');
    }
    if (max != null && value > max) {
      throw FormatException('Sensor field "$key" ($value) must be <= $max.');
    }
    return value;
  }
}
