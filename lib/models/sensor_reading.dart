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
  /// Raw light intensity (e.g. lux or LDR reading) when supplied separately from W/m².
  final double? lightIntensity;
  /// Physical dust-sensor measurement (e.g. µg/m³ or index) when a dust sensor is connected.
  /// Remains `null` unless explicitly supplied by hardware; never fabricated.
  final double? dustLevel;
  /// Effective calibrated solar panel aperture area in m² (null unless configured/provided).
  final double? panelAreaM2;
  /// System status string when received from Firebase `/solar_system/live_data` (`status`).
  final String? systemStatus;
  /// Explicit ambient sensor label when reported by hardware (e.g. `'ESP32 SHT31 Sensor'`).
  final String? ambientSensorName;
  /// True when any hardware sensor status field (`sht31Status`, `ds18b20Status`, `currentStatus`, etc.) reports an error/fault.
  final bool hasHardwareSensorFault;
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
    this.lightIntensity,
    this.dustLevel,
    this.panelAreaM2,
    this.systemStatus,
    this.ambientSensorName,
    this.hasHardwareSensorFault = false,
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
        solarIrradianceWm2,
        lightIntensity,
        dustLevel,
      ].whereType<double>().length;

  /// True when at least one channel is reporting but either a hardware sensor
  /// status flag reports a fault, or core electrical/environmental groups are
  /// incomplete (unless the board explicitly reports `sensorStatus: "OK"` for
  /// all physically installed sensors).
  bool get isPartialTelemetry {
    if (activeChannelCount == 0) return false;
    if (hasHardwareSensorFault) return true;
    final hasElectricalAny = panelVoltage != null ||
        panelCurrent != null ||
        powerWatts != null ||
        panelPower != null;
    final hasEnvironmental = ambientTemperature != null && humidity != null;
    if (systemStatus?.trim().toUpperCase() == 'OK' &&
        hasEnvironmental &&
        (hasElectricalAny || panelTemperature != null)) {
      return false;
    }
    final hasFullElectrical = panelVoltage != null && panelCurrent != null;
    return !(hasFullElectrical && hasEnvironmental);
  }

  /// Parses an ISO-8601 string or epoch seconds/milliseconds into a local [DateTime].
  /// Rejects small boot-uptime counters (< 1e9 seconds) so 1970 dates are never fabricated.
  static DateTime? parseFirebaseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      final parsed = DateTime.tryParse(trimmed);
      if (parsed != null) return parsed.toLocal();
      final numeric = num.tryParse(trimmed);
      if (numeric != null && numeric.isFinite) {
        return parseFirebaseTimestamp(numeric);
      }
      return null;
    }
    if (raw is num && raw.isFinite) {
      final val = raw.toInt();
      if (val >= 1000000000000) {
        return DateTime.fromMillisecondsSinceEpoch(val, isUtc: true).toLocal();
      }
      if (val >= 1000000000) {
        return DateTime.fromMillisecondsSinceEpoch(val * 1000, isUtc: true)
            .toLocal();
      }
    }
    return null;
  }

  /// Null-safe parser for real-world Firebase `/devices/{id}/latest` and
  /// `/devices/{id}/sensorData` payloads supporting flat keys and nested sensor
  /// sub-maps (`INA226`, `SHT31`, `DHT11`, `DHT22`, `DS18B20`, `BH1750`, `LDR`,
  /// `dust`, `battery`). Missing channels always remain `null`.
  factory SensorReading.fromFirebaseDeviceTelemetry(
    Map<dynamic, dynamic> rawMap, {
    DateTime? receivedAt,
  }) {
    Map<dynamic, dynamic>? subMap(List<String> keys) {
      for (final k in keys) {
        final v = rawMap[k];
        if (v is Map) return v;
      }
      return null;
    }

    dynamic pick(List<String> keys, {Map<dynamic, dynamic>? nested}) {
      for (final k in keys) {
        if (rawMap.containsKey(k) && rawMap[k] != null) return rawMap[k];
      }
      if (nested != null) {
        for (final k in keys) {
          if (nested.containsKey(k) && nested[k] != null) return nested[k];
        }
      }
      return null;
    }

    final ina = subMap(const ['INA226', 'ina226', 'solar', 'panel']);
    final sht = subMap(
      const ['SHT31', 'sht31', 'DHT11', 'dht11', 'DHT22', 'dht22', 'environment'],
    );
    final ds = subMap(const ['DS18B20', 'ds18b20']);
    final bh = subMap(const ['BH1750', 'bh1750', 'LDR', 'ldr', 'light_sensor']);
    final dustMap = subMap(const ['dust', 'dust_sensor', 'soiling']);
    final battMap = subMap(const ['battery', 'Battery']);

    final voltageV = _safeNumber(
      pick(
        const [
          'voltage_v',
          'voltageV',
          'panel_voltage',
          'panelVoltage',
          'solar_voltage',
          'solarVoltage',
          'bus_voltage',
          'busVoltage',
          'voltage',
          'v',
        ],
        nested: ina,
      ),
      min: 0,
      max: 2000,
    );
    final currentA = _safeNumber(
      pick(
        const [
          'current_a',
          'currentA',
          'panel_current',
          'panelCurrent',
          'solar_current',
          'solarCurrent',
          'current',
          'i',
        ],
        nested: ina,
      ),
      min: -500,
      max: 500,
    );

    final rawPowerUnit =
        (rawMap['power_unit'] ?? rawMap['powerUnit'] ?? ina?['power_unit'])
            ?.toString()
            .trim()
            .toLowerCase();
    double? powerW = _safeNumber(
      pick(
        const ['power_w', 'powerW', 'solar_power', 'solarPower', 'power', 'p'],
        nested: ina,
      ),
      min: 0,
      max: 1000000,
    );
    double? panelPowerKw;
    final rawPanelPower = _safeNumber(
      pick(const ['panel_power', 'panelPower'], nested: ina),
      min: 0,
      max: 1000000,
    );
    if (rawPanelPower != null) {
      if (rawPowerUnit == 'kw') {
        panelPowerKw = rawPanelPower;
        powerW ??= rawPanelPower * 1000.0;
      } else {
        powerW ??= rawPanelPower;
        panelPowerKw = rawPanelPower / 1000.0;
      }
    } else if (powerW != null) {
      panelPowerKw = powerW / 1000.0;
    }

    final ambientTemp = _safeNumber(
      pick(
        const [
          'ambientTemp',
          'ambient_temperature',
          'ambientTemperature',
          'ambient_temp',
          'air_temperature',
          'airTemperature',
          'temperature',
          'temp',
        ],
        nested: sht,
      ),
      min: -50,
      max: 100,
    );
    final humidity = _safeNumber(
      pick(
        const ['humidity', 'relative_humidity', 'relativeHumidity', 'rh'],
        nested: sht,
      ),
      min: 0,
      max: 100,
    );

    final rawPanelTemp = _safeNumber(
      pick(
        const [
          'panelTemp',
          'panel_temperature',
          'panelTemperature',
          'panel_temp',
          'surface_temperature',
          'surfaceTemperature',
          'surfaceTemp',
          'module_temp',
          'moduleTemp',
          'ds18b20_temp',
          'ds18b20Temp',
        ],
        nested: ds,
      ) ??
          (ds?['temperature']),
      min: -50,
      max: 150,
    );
    // Reject DS18B20 hardware fault / power-on reset sentinel values.
    final panelTemp =
        (rawPanelTemp == -127.0 || rawPanelTemp == 85.0) ? null : rawPanelTemp;

    final irradiance = _safeNumber(
      pick(
        const [
          'irradiance_wm2',
          'irradianceWm2',
          'solar_irradiance',
          'solarIrradiance',
          'irradiance',
        ],
        nested: bh,
      ),
      min: 0,
      max: 2500,
    );
    final lightIntensity = _safeNumber(
      pick(
        const [
          'light_intensity',
          'lightIntensity',
          'light_lux',
          'lightLux',
          'light',
          'lux',
          'ldr',
          'bh1750',
        ],
        nested: bh,
      ),
      min: 0,
      max: 200000,
    );
    final dustLevel = _safeNumber(
      pick(
        const [
          'dust_density',
          'dustDensity',
          'dust_ugm3',
          'dustUgm3',
          'dust_level',
          'dustLevel',
          'pm25_hardware',
          'dust',
        ],
        nested: dustMap,
      ) ??
          (dustMap?['value'] ?? dustMap?['level']),
      min: 0,
      max: 10000,
    );

    final batteryVoltage = _safeNumber(
      pick(
        const ['battery_voltage', 'batteryVoltage', 'battery_v', 'batteryV'],
        nested: battMap,
      ) ??
          battMap?['voltage'],
      min: 0,
      max: 200,
    );
    final batteryCurrent = _safeNumber(
      pick(
        const ['battery_current', 'batteryCurrent', 'battery_a', 'batteryA'],
        nested: battMap,
      ) ??
          battMap?['current'],
      min: -500,
      max: 500,
    );
    final batteryPct = _safeNumber(
      pick(
        const [
          'battery_percentage',
          'batteryPercentage',
          'batteryPercent',
          'battery_soc',
          'batterySoc',
          'battery_level',
          'batteryLevel',
        ],
        nested: battMap,
      ) ??
          (battMap?['percentage'] ?? battMap?['soc']),
      min: 0,
      max: 100,
    );
    final dailyEnergy = _safeNumber(
      pick(const ['daily_energy', 'dailyEnergy', 'energy_kwh', 'energyKwh']),
      min: 0,
      max: 100000,
    );
    final panelArea = _safeNumber(
      pick(const ['panel_area_m2', 'panelAreaM2']),
      min: 0,
      max: 10000,
    );

    String? statusStr;
    final rawStatus = pick(
      const ['status', 'sensorStatus', 'sensor_status', 'battery_status'],
      nested: battMap,
    );
    if (rawStatus != null) {
      final trimmed = rawStatus.toString().trim();
      if (trimmed.isNotEmpty) statusStr = trimmed;
    }

    final hasSht31 = rawMap.containsKey('sht31Status') ||
        rawMap.containsKey('SHT31') ||
        rawMap.containsKey('sht31');
    final ambientSensorName = hasSht31 ? 'ESP32 SHT31 Sensor' : null;

    bool isFaultValue(dynamic v) {
      if (v == null) return false;
      final s = v.toString().trim().toUpperCase();
      return s == 'ERROR' ||
          s == 'ERR' ||
          s == 'FAIL' ||
          s == 'FAILED' ||
          s == 'FAULT' ||
          s == 'DISCONNECTED' ||
          s == 'MISSING' ||
          s == 'NOT_FOUND';
    }

    final hasFault = isFaultValue(rawMap['sensorStatus']) ||
        isFaultValue(rawMap['sensor_status']) ||
        isFaultValue(rawMap['sht31Status']) ||
        isFaultValue(rawMap['ds18b20Status']) ||
        isFaultValue(rawMap['currentStatus']) ||
        isFaultValue(rawMap['ina226Status']) ||
        (rawPanelTemp == -127.0 || rawPanelTemp == 85.0);

    final parsedTs = parseFirebaseTimestamp(
      pick(const [
        'last_seen',
        'lastSeen',
        'heartbeat_utc',
        'heartbeatUtc',
        'timestamp',
        'timestamp_ms',
        'timestampMs',
        'received_at',
        'receivedAt',
        'updated_at',
        'updatedAt',
        'ts',
      ]),
    );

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
      lightIntensity: lightIntensity,
      dustLevel: dustLevel,
      panelAreaM2: panelArea,
      systemStatus: statusStr,
      ambientSensorName: ambientSensorName,
      hasHardwareSensorFault: hasFault,
      receivedAt: receivedAt ?? parsedTs ?? DateTime.now(),
    );
  }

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
    final lightIntensity = _safeNumber(
      rawMap['light_intensity'] ?? rawMap['light'] ?? rawMap['lux'] ?? rawMap['ldr'],
      min: 0,
      max: 200000,
    );
    final dustLevel = _safeNumber(
      rawMap['dust'] ?? rawMap['dust_density'] ?? rawMap['dust_ugm3'],
      min: 0,
      max: 10000,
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
      lightIntensity: lightIntensity,
      dustLevel: dustLevel,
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
    final lightKey = json.containsKey('light_intensity')
        ? 'light_intensity'
        : (json.containsKey('lux') ? 'lux' : 'light');
    final lightIntensity = _optionalDouble(
      json,
      lightKey,
      min: 0,
      max: 200000,
    );
    final dustKey = json.containsKey('dust_density')
        ? 'dust_density'
        : (json.containsKey('dust_ugm3') ? 'dust_ugm3' : 'dust');
    final dustLevel = _optionalDouble(
      json,
      dustKey,
      min: 0,
      max: 10000,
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
      solarIrradianceWm2,
      lightIntensity,
      dustLevel,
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
      lightIntensity: lightIntensity,
      dustLevel: dustLevel,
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
        if (lightIntensity != null) 'light_intensity': lightIntensity,
        if (dustLevel != null) 'dust_density': dustLevel,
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
