import 'dart:math' as math;

import '../models/air_quality_data.dart';
import '../models/maintenance_record.dart';
import '../models/sensor_reading.dart';
import '../models/solar_diagnosis.dart';
import '../models/weather_data.dart';

/// Deterministic, evidence-based solar performance & efficiency diagnosis engine.
///
/// Strictly separates:
///   - Physical ESP32/Firebase hardware readings
///   - Open-Meteo regional weather estimates
///   - Open-Meteo regional air-quality model estimates
///   - Model-derived expected-output estimates
///   - Unavailable/unknown specifications or missing sensors
class SolarDiagnosisEngine {
  static const double _baselineDerateFactor = 0.82;
  static const double _tempCoeffPerC = -0.004; // typical silicon PV ~-0.4%/°C

  const SolarDiagnosisEngine._();

  static SolarDiagnosisReport analyze({
    required SensorReading? currentReading,
    required List<SensorReading> history,
    required bool isEsp32Connected,
    bool isFreshnessUnverified = false,
    bool isSimulated = false,
    WeatherSnapshot? weather,
    AirQualitySnapshot? airQuality,
    double ratedCapacityKwp = 0,
    double? panelOrientationDeg,
    double? panelTiltDeg,
    List<MaintenanceRecord> maintenanceRecords = const <MaintenanceRecord>[],
    DateTime? now,
  }) {
    final evalTime = now ?? DateTime.now();
    final hwSource = isSimulated
        ? EvidenceSourceType.demoData
        : EvidenceSourceType.liveHardware;

    final unknownSpecs = <String>[
      if (ratedCapacityKwp <= 0) 'Rated panel capacity: Unknown',
      if (panelOrientationDeg == null) 'Panel orientation (azimuth): Unknown',
      if (panelTiltDeg == null) 'Panel tilt angle: Unknown',
    ];

    final hasUnverifiedUnits =
        currentReading?.hasUnverifiedElectricalUnits ?? false;
    final hardwareAvailable =
        currentReading != null && (isEsp32Connected || isSimulated);

    final actualPowerW = (hardwareAvailable && !hasUnverifiedUnits)
        ? currentReading.effectivePowerWatts
        : null;
    final hwIrradiance =
        hardwareAvailable ? currentReading.solarIrradianceWm2 : null;
    final hwDust = hardwareAvailable ? currentReading.dustLevel : null;
    final hwPanelTemp =
        hardwareAvailable ? currentReading.panelTemperature : null;
    final hwAmbientTemp =
        hardwareAvailable ? currentReading.ambientTemperature : null;
    final hwHumidity = hardwareAvailable ? currentReading.humidity : null;

    // Irradiance: prefer physical sensor; otherwise clearly mark as Open-Meteo weather model.
    final radiationWm2 = hwIrradiance ?? weather?.shortwaveRadiationWm2;
    final radiationFromHardware = hwIrradiance != null;
    final cloudPct = weather?.cloudCoverPct;
    final weatherAmbientTemp = weather?.temperatureC;
    final effectiveAmbientTemp = hwAmbientTemp ?? weatherAmbientTemp;
    final effectiveHumidity = hwHumidity ?? weather?.relativeHumidityPct;

    // Dust status rule: NEVER claim clean or dirty without physical dust sensor.
    final String dustStatusLabel;
    if (hwDust != null) {
      if (hwDust >= 120) {
        dustStatusLabel = 'High dust reading (${hwDust.toStringAsFixed(0)})';
      } else if (hwDust >= 55) {
        dustStatusLabel = 'Moderate dust reading (${hwDust.toStringAsFixed(0)})';
      } else {
        dustStatusLabel = 'Low dust reading (${hwDust.toStringAsFixed(0)})';
      }
    } else {
      dustStatusLabel = 'Dust status unavailable';
    }

    // Expected power model estimate (uses available radiation + temperature derating).
    final expectedPowerW = _estimateExpectedPowerW(
      ratedCapacityKwp: ratedCapacityKwp,
      radiationWm2: radiationWm2,
      panelTempC: hwPanelTemp,
      ambientTempC: effectiveAmbientTemp,
    );

    double? performanceRatioPct;
    double? deviationPct;
    if (actualPowerW != null && expectedPowerW != null && expectedPowerW > 5.0) {
      performanceRatioPct = (actualPowerW / expectedPowerW) * 100.0;
      deviationPct = ((actualPowerW - expectedPowerW) / expectedPowerW) * 100.0;
    }

    final factors = <DiagnosisFactor>[];
    final recommendations = <MaintenanceRecommendation>[];

    // Time-of-day context (local time).
    final hour = evalTime.toLocal().hour;
    final isLowSunHour = hour < 8 || hour >= 17;

    // ── A. Reduced sunlight (low radiation, clouds, or early/late day) ─────
    final isLowRadiation = radiationWm2 != null && radiationWm2 < 350;
    final isHighCloud = cloudPct != null && cloudPct >= 65;
    if (isHighCloud) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.reducedSunlight,
          severity: cloudPct >= 85
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          title: 'High cloud coverage',
          evidence:
              'Open-Meteo weather model reports ${cloudPct.toStringAsFixed(0)}% cloud cover over Hosur.',
          source: EvidenceSourceType.openMeteoWeather,
        ),
      );
    }
    if (isLowRadiation) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.reducedSunlight,
          severity: radiationWm2 < 180
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          title: 'Low solar radiation',
          evidence: radiationFromHardware
              ? 'Hardware irradiance sensor reads ${radiationWm2.toStringAsFixed(0)} W/m².'
              : 'Open-Meteo shortwave radiation estimate is ${radiationWm2.toStringAsFixed(0)} W/m².',
          source: radiationFromHardware
              ? hwSource
              : EvidenceSourceType.openMeteoWeather,
          confirmed: radiationFromHardware,
        ),
      );
    }
    if (isLowSunHour && (actualPowerW == null || actualPowerW < (expectedPowerW ?? 100) + 10)) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.reducedSunlight,
          severity: DiagnosisSeverity.low,
          title: 'Low sun angle (morning/evening)',
          evidence:
              'Evaluation time is ${evalTime.toLocal().hour.toString().padLeft(2, '0')}:${evalTime.toLocal().minute.toString().padLeft(2, '0')} local time, when natural insolation is reduced.',
          source: EvidenceSourceType.modelEstimate,
        ),
      );
    }

    // ── B. Possible dust accumulation ───────────────────────────────────────
    final underperformingInStrongSun = performanceRatioPct != null &&
        performanceRatioPct < 75 &&
        radiationWm2 != null &&
        radiationWm2 >= 450 &&
        (cloudPct == null || cloudPct < 45);

    if (hwDust != null && hwDust >= 80) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.dustAccumulation,
          severity: hwDust >= 120
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          title: 'Elevated physical dust reading',
          evidence:
              'Connected dust sensor reports ${hwDust.toStringAsFixed(0)} (above clean baseline).',
          source: hwSource,
          confirmed: true,
        ),
      );
      recommendations.add(
        MaintenanceRecommendation(
          title: 'Inspect and clean solar panel surface',
          description:
              'Physical dust sensor readings are elevated. Safely inspect the array for dust buildup before cleaning.',
          priority: hwDust >= 120
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          source: hwSource,
        ),
      );
    } else if (underperformingInStrongSun) {
      final prText = performanceRatioPct.toStringAsFixed(0);
      final radText = radiationWm2.toStringAsFixed(0);
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.dustAccumulation,
          severity: performanceRatioPct < 60
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          title: 'Possible dust accumulation or soiling',
          evidence:
              'Output is $prText% of the model estimate under $radText W/m² radiation with low clouds. No physical dust sensor is connected, so soiling is unconfirmed.',
          source: EvidenceSourceType.modelEstimate,
        ),
      );
      recommendations.add(
        const MaintenanceRecommendation(
          title: 'Inspect panel cleanliness',
          description:
              'Output is below expectation under clear sunlight. Visually inspect for dust, bird droppings, or shading and compare performance under similar radiation conditions.',
          priority: DiagnosisSeverity.medium,
          source: EvidenceSourceType.modelEstimate,
        ),
      );
    }

    // ── C. High temperature ─────────────────────────────────────────────────
    if (hwPanelTemp != null && hwPanelTemp >= 45) {
      final estLossPct = ((hwPanelTemp - 25.0) * 0.4).clamp(0.0, 30.0);
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.highTemperature,
          severity: hwPanelTemp >= 55
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.medium,
          title: 'Elevated panel surface temperature',
          evidence:
              'Panel temperature probe measures ${hwPanelTemp.toStringAsFixed(1)} °C (~${estLossPct.toStringAsFixed(1)}% estimated silicon thermal loss relative to 25 °C STC).',
          source: hwSource,
          confirmed: true,
        ),
      );
      recommendations.add(
        MaintenanceRecommendation(
          title: 'Monitor panel temperature',
          description:
              'Panel surface is ${hwPanelTemp.toStringAsFixed(1)} °C. Ensure rear-side airflow is unobstructed to limit heat-related output reduction.',
          priority: hwPanelTemp >= 55
              ? DiagnosisSeverity.high
              : DiagnosisSeverity.low,
          source: hwSource,
        ),
      );
    } else if (hwPanelTemp == null &&
        weatherAmbientTemp != null &&
        weatherAmbientTemp >= 35) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.highTemperature,
          severity: DiagnosisSeverity.low,
          title: 'High regional ambient temperature',
          evidence:
              'Open-Meteo estimates ${weatherAmbientTemp.toStringAsFixed(1)} °C ambient air in Hosur; panel surface temperature probe is unavailable.',
          source: EvidenceSourceType.openMeteoWeather,
        ),
      );
    }

    // ── D. Electrical or hardware issues ────────────────────────────────────
    if (hasUnverifiedUnits && hardwareAvailable) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.electricalIssue,
          severity: DiagnosisSeverity.medium,
          title: 'Electrical unit verification pending',
          evidence:
              'INA226 voltage/current/power units from SolarMonitoring/ are pending firmware scale verification and are excluded from power-ratio diagnosis.',
          source: hwSource,
        ),
      );
      recommendations.add(
        MaintenanceRecommendation(
          title: 'Verify INA226 sensor calibration',
          description:
              'Confirm voltage (V), current (A), and power (W) units in ESP32 firmware so expected-vs-actual power diagnostics can run accurately.',
          priority: DiagnosisSeverity.medium,
          source: hwSource,
        ),
      );
    } else if (hardwareAvailable && !hasUnverifiedUnits) {
      final v = currentReading.panelVoltage;
      final i = currentReading.panelCurrent;
      if (v != null &&
          i != null &&
          radiationWm2 != null &&
          radiationWm2 >= 300 &&
          !isLowSunHour) {
        if (v < 0 || i < 0) {
          factors.add(
            DiagnosisFactor(
              category: DiagnosisCauseCategory.electricalIssue,
              severity: DiagnosisSeverity.high,
              title: 'Abnormal negative electrical reading',
              evidence:
                  'Hardware reports ${v.toStringAsFixed(2)} V / ${i.toStringAsFixed(2)} A. Check sensor polarity or shunt wiring.',
              source: hwSource,
              confirmed: true,
            ),
          );
          recommendations.add(
            MaintenanceRecommendation(
              title: 'Check electrical connections and polarity',
              description:
                  'Inspect INA226 shunt polarity, cable terminations, and connector continuity.',
              priority: DiagnosisSeverity.high,
              source: hwSource,
            ),
          );
        } else if (v > 0 && i == 0 && (actualPowerW ?? 0) <= 0.1) {
          factors.add(
            DiagnosisFactor(
              category: DiagnosisCauseCategory.electricalIssue,
              severity: DiagnosisSeverity.high,
              title: 'Zero current with voltage present',
              evidence:
                  'Panel reads ${v.toStringAsFixed(2)} V but ${i.toStringAsFixed(2)} A under ${radiationWm2.toStringAsFixed(0)} W/m² radiation — possible open circuit, disconnected load, or controller cutoff.',
              source: hwSource,
            ),
          );
          recommendations.add(
            MaintenanceRecommendation(
              title: 'Check electrical connections and load path',
              description:
                  'Verify breaker/fuse status, charge-controller input, and MC4 connectors while observing DC safety precautions.',
              priority: DiagnosisSeverity.high,
              source: hwSource,
            ),
          );
        } else if (performanceRatioPct != null && performanceRatioPct < 45) {
          factors.add(
            DiagnosisFactor(
              category: DiagnosisCauseCategory.electricalIssue,
              severity: DiagnosisSeverity.high,
              title: 'Severely reduced power output',
              evidence:
                  'Measured ${actualPowerW?.toStringAsFixed(1) ?? '--'} W vs ${expectedPowerW?.toStringAsFixed(1) ?? '--'} W estimated (${performanceRatioPct.toStringAsFixed(0)}%). Possible wiring fault, partial shading, or inverter clipping.',
              source: hwSource,
            ),
          );
          recommendations.add(
            MaintenanceRecommendation(
              title: 'Inspect wiring and junction connections',
              description:
                  'Check for loose terminals, unexpected voltage drops, shading, or measurement-sensor faults before assuming soiling.',
              priority: DiagnosisSeverity.high,
              source: hwSource,
            ),
          );
        }
      }
    }

    // ── E. Environmental effects (rain, humidity, high regional PM) ─────────
    if (weather != null) {
      if ((weather.precipitationMm ?? 0) > 0) {
        factors.add(
          DiagnosisFactor(
            category: DiagnosisCauseCategory.environmentalEffect,
            severity: DiagnosisSeverity.medium,
            title: 'Active precipitation',
            evidence:
                'Open-Meteo weather data reports ${weather.precipitationMm!.toStringAsFixed(2)} mm precipitation (${weather.conditionLabel}).',
            source: EvidenceSourceType.openMeteoWeather,
          ),
        );
      }
      if (effectiveHumidity != null && effectiveHumidity >= 82) {
        factors.add(
          DiagnosisFactor(
            category: DiagnosisCauseCategory.environmentalEffect,
            severity: DiagnosisSeverity.low,
            title: 'High relative humidity',
            evidence: hwHumidity != null
                ? 'Hardware humidity sensor reads ${hwHumidity.toStringAsFixed(0)}%; sustained high humidity can encourage moisture-dust adhesion.'
                : 'Open-Meteo estimates ${effectiveHumidity.toStringAsFixed(0)}% relative humidity in Hosur.',
            source: hwHumidity != null
                ? hwSource
                : EvidenceSourceType.openMeteoWeather,
          ),
        );
      }
    }
    if (airQuality != null &&
        airQuality.pm10 != null &&
        airQuality.pm10! >= 80) {
      factors.add(
        DiagnosisFactor(
          category: DiagnosisCauseCategory.environmentalEffect,
          severity: DiagnosisSeverity.low,
          title: 'Elevated airborne dust estimate (PM10)',
          evidence:
              'Open-Meteo atmospheric model estimates PM10 at ${airQuality.pm10!.toStringAsFixed(1)} µg/m³ in Hosur (regional estimate, not a panel dust sensor).',
          source: EvidenceSourceType.openMeteoAirQuality,
        ),
      );
    }

    // ── Cloud-aware maintenance recommendation rule ─────────────────────────
    // NEVER recommend cleaning solely because output is low during cloudy weather.
    if (isHighCloud || isLowRadiation) {
      recommendations.add(
        const MaintenanceRecommendation(
          title: 'Reassess output when cloud coverage decreases',
          description:
              'Current sunlight is limited by clouds or low radiation. Do not clean panels solely due to low output during cloudy weather — re-check performance ratio under clear sun.',
          priority: DiagnosisSeverity.low,
          source: EvidenceSourceType.openMeteoWeather,
        ),
      );
    }

    if (recommendations.isEmpty) {
      if (!hardwareAvailable) {
        recommendations.add(
          const MaintenanceRecommendation(
            title: 'Connect ESP32 hardware telemetry',
            description:
                'Regional weather and air-quality estimates are independent of your circuit. Connect the ESP32 via Firebase to diagnose actual panel output.',
            priority: DiagnosisSeverity.low,
            source: EvidenceSourceType.unavailable,
          ),
        );
      } else {
        recommendations.add(
          const MaintenanceRecommendation(
            title: 'Continue comparing output under similar radiation',
            description:
                'No critical faults detected from currently available readings. Track daily performance under clear midday sunlight to spot gradual soiling.',
            priority: DiagnosisSeverity.low,
            source: EvidenceSourceType.modelEstimate,
          ),
        );
      }
    }

    // Sort factors highest severity first.
    int rank(DiagnosisSeverity s) {
      switch (s) {
        case DiagnosisSeverity.high:
          return 0;
        case DiagnosisSeverity.medium:
          return 1;
        case DiagnosisSeverity.low:
          return 2;
      }
    }

    factors.sort((a, b) => rank(a.severity).compareTo(rank(b.severity)));

    // ── Align historical hardware readings with Open-Meteo hourly points ───
    final dailyPoints = _alignHistoryWithWeather(
      history: history,
      weather: weather,
      ratedCapacityKwp: ratedCapacityKwp,
      cutoff: evalTime.subtract(const Duration(hours: 24)),
    );
    final weeklyPoints = _alignHistoryWithWeather(
      history: history,
      weather: weather,
      ratedCapacityKwp: ratedCapacityKwp,
      cutoff: evalTime.subtract(const Duration(days: 7)),
    );

    final cleaningImpact = _computeCleaningImpact(
      history: history,
      records: maintenanceRecords,
    );

    // ── Summary Headline & Environmental Summary ────────────────────────────
    final envParts = <String>[
      if (weather != null) weather.conditionLabel,
      if (cloudPct != null) '${cloudPct.toStringAsFixed(0)}% clouds',
      if (weather?.windSpeedKmh != null)
        '${weather!.windSpeedKmh!.toStringAsFixed(1)} km/h wind',
      if (weather?.precipitationMm != null && weather!.precipitationMm! > 0)
        '${weather.precipitationMm!.toStringAsFixed(2)} mm rain',
    ];
    final environmentalSummary = envParts.isEmpty
        ? 'Open-Meteo weather context unavailable'
        : envParts.join(' · ');

    final String headline;
    final String detail;
    if (!hardwareAvailable) {
      headline = 'Hardware telemetry offline';
      detail =
          'Connect the ESP32 circuit via Firebase to compare actual electrical output against Hosur solar radiation. Weather estimates are never substituted for hardware data.';
    } else if (hasUnverifiedUnits) {
      headline = 'Electrical unit verification pending';
      detail =
          'Hardware sensors are streaming, but INA226 units require verification before calculating expected-vs-actual performance ratio.';
    } else if (isFreshnessUnverified) {
      headline = 'Freshness unverified — awaiting live change';
      detail =
          'Initial Firebase snapshot loaded without confirmed hardware timestamp change.';
    } else if (performanceRatioPct != null) {
      if (performanceRatioPct >= 80) {
        headline = 'Performing near expected output';
        detail =
            'Measured output is ${performanceRatioPct.toStringAsFixed(0)}% of the model-estimated baseline under ${radiationWm2?.toStringAsFixed(0) ?? '--'} W/m² radiation.';
      } else if (isHighCloud || isLowRadiation) {
        headline = 'Reduced output likely driven by limited sunlight';
        detail =
            'Measured output is ${performanceRatioPct.toStringAsFixed(0)}% of estimate while Open-Meteo reports ${cloudPct?.toStringAsFixed(0) ?? '--'}% clouds / ${radiationWm2?.toStringAsFixed(0) ?? '--'} W/m² radiation.';
      } else {
        headline = 'Output below clear-sky expectation';
        detail =
            'Measured output is ${performanceRatioPct.toStringAsFixed(0)}% of the model estimate. Review the contributing factors below before taking maintenance action.';
      }
    } else {
      headline = 'Monitoring environmental & hardware context';
      detail =
          'Both power output and solar radiation (plus rated capacity) are required to compute a performance ratio.';
    }

    return SolarDiagnosisReport(
      summaryHeadline: headline,
      summaryDetail: detail,
      actualPowerW: actualPowerW,
      expectedPowerW: expectedPowerW,
      performanceRatioPct: performanceRatioPct,
      deviationPct: deviationPct,
      solarRadiationWm2: radiationWm2,
      radiationIsFromHardware: radiationFromHardware,
      cloudCoverPct: cloudPct,
      panelTemperatureC: hwPanelTemp,
      ambientTemperatureC: effectiveAmbientTemp,
      humidityPct: effectiveHumidity,
      dustLevel: hwDust,
      dustStatusLabel: dustStatusLabel,
      environmentalSummary: environmentalSummary,
      unknownSpecs: unknownSpecs,
      factors: factors,
      recommendations: recommendations,
      dailyPoints: dailyPoints,
      weeklyPoints: weeklyPoints,
      cleaningImpact: cleaningImpact,
      hardwareAvailable: hardwareAvailable,
      isHardwareSimulated: isSimulated,
      hasUnverifiedElectricalUnits: hasUnverifiedUnits,
      evaluatedAt: evalTime,
    );
  }

  static double? _estimateExpectedPowerW({
    required double ratedCapacityKwp,
    required double? radiationWm2,
    required double? panelTempC,
    required double? ambientTempC,
  }) {
    if (ratedCapacityKwp <= 0 || radiationWm2 == null || radiationWm2 < 0) {
      return null;
    }
    final ratedWatts = ratedCapacityKwp * 1000.0;
    // Estimate module cell temperature via standard NOCT approximation if probe is missing.
    final estCellTemp = panelTempC ??
        (ambientTempC != null
            ? ambientTempC + ((45.0 - 20.0) / 800.0) * radiationWm2
            : 25.0);
    final tempFactor = (1.0 + _tempCoeffPerC * (estCellTemp - 25.0))
        .clamp(0.65, 1.10);
    return math.max(
      0.0,
      ratedWatts * (radiationWm2 / 1000.0) * _baselineDerateFactor * tempFactor,
    );
  }

  static List<AlignedPerformancePoint> _alignHistoryWithWeather({
    required List<SensorReading> history,
    required WeatherSnapshot? weather,
    required double ratedCapacityKwp,
    required DateTime cutoff,
  }) {
    final filtered = history
        .where((r) => !r.receivedAt.isBefore(cutoff))
        .toList()
      ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    if (filtered.isEmpty) return const <AlignedPerformancePoint>[];

    final hourly = weather?.hourly ?? const <HourlyWeatherPoint>[];
    final points = <AlignedPerformancePoint>[];

    for (final reading in filtered) {
      HourlyWeatherPoint? nearest;
      var bestDiffMin = 91;
      for (final h in hourly) {
        final diffMin = reading.receivedAt.difference(h.time).inMinutes.abs();
        if (diffMin < bestDiffMin) {
          bestDiffMin = diffMin;
          nearest = h;
        }
      }
      final rad = reading.solarIrradianceWm2 ?? nearest?.shortwaveRadiationWm2;
      final expectedW = _estimateExpectedPowerW(
        ratedCapacityKwp: ratedCapacityKwp,
        radiationWm2: rad,
        panelTempC: reading.panelTemperature,
        ambientTempC: reading.ambientTemperature ?? nearest?.temperatureC,
      );
      points.add(
        AlignedPerformancePoint(
          timestamp: reading.receivedAt,
          actualPowerW: reading.hasUnverifiedElectricalUnits
              ? null
              : reading.effectivePowerWatts,
          expectedPowerW: expectedW,
          solarRadiationWm2: rad,
          cloudCoverPct: nearest?.cloudCoverPct,
          dustLevel: reading.dustLevel,
        ),
      );
    }
    return points;
  }

  static CleaningImpactComparison? _computeCleaningImpact({
    required List<SensorReading> history,
    required List<MaintenanceRecord> records,
  }) {
    if (records.isEmpty || history.isEmpty) return null;
    final cleanRecord = records.first;
    final ts = cleanRecord.timestamp;
    final beforeStart = ts.subtract(const Duration(days: 7));
    final afterEnd = ts.add(const Duration(days: 7));

    final before = history
        .where(
          (r) =>
              !r.hasUnverifiedElectricalUnits &&
              r.effectivePowerWatts != null &&
              r.receivedAt.isBefore(ts) &&
              !r.receivedAt.isBefore(beforeStart),
        )
        .map((r) => r.effectivePowerWatts!)
        .toList();
    final after = history
        .where(
          (r) =>
              !r.hasUnverifiedElectricalUnits &&
              r.effectivePowerWatts != null &&
              r.receivedAt.isAfter(ts) &&
              !r.receivedAt.isAfter(afterEnd),
        )
        .map((r) => r.effectivePowerWatts!)
        .toList();

    if (before.isEmpty || after.isEmpty) return null;
    final avgBefore = before.reduce((a, b) => a + b) / before.length;
    final avgAfter = after.reduce((a, b) => a + b) / after.length;
    return CleaningImpactComparison(
      cleaningDate: ts,
      avgPowerBeforeW: avgBefore,
      avgPowerAfterW: avgAfter,
      samplesBefore: before.length,
      samplesAfter: after.length,
    );
  }
}
