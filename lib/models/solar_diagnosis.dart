/// Cause categories evaluated by [SolarDiagnosisEngine].
enum DiagnosisCauseCategory {
  reducedSunlight,
  dustAccumulation,
  highTemperature,
  electricalIssue,
  environmentalEffect;

  String get title {
    switch (this) {
      case DiagnosisCauseCategory.reducedSunlight:
        return 'Reduced sunlight';
      case DiagnosisCauseCategory.dustAccumulation:
        return 'Possible dust accumulation';
      case DiagnosisCauseCategory.highTemperature:
        return 'High temperature';
      case DiagnosisCauseCategory.electricalIssue:
        return 'Electrical or hardware issue';
      case DiagnosisCauseCategory.environmentalEffect:
        return 'Environmental effects';
    }
  }
}

enum DiagnosisSeverity {
  high,
  medium,
  low;

  String get label {
    switch (this) {
      case DiagnosisSeverity.high:
        return 'HIGH';
      case DiagnosisSeverity.medium:
        return 'MEDIUM';
      case DiagnosisSeverity.low:
        return 'LOW';
    }
  }
}

/// Data provenance classification for every diagnostic statement.
enum EvidenceSourceType {
  liveHardware,
  openMeteoWeather,
  openMeteoAirQuality,
  modelEstimate,
  unavailable,
  demoData;

  String get label {
    switch (this) {
      case EvidenceSourceType.liveHardware:
        return 'LIVE HARDWARE DATA';
      case EvidenceSourceType.openMeteoWeather:
        return 'WEATHER DATA';
      case EvidenceSourceType.openMeteoAirQuality:
        return 'MODEL-BASED AIR QUALITY DATA';
      case EvidenceSourceType.modelEstimate:
        return 'MODEL ESTIMATE';
      case EvidenceSourceType.unavailable:
        return 'UNAVAILABLE';
      case EvidenceSourceType.demoData:
        return 'DEMO DATA';
    }
  }
}

/// One evidence-backed contributing factor explaining solar output deviation.
class DiagnosisFactor {
  final DiagnosisCauseCategory category;
  final DiagnosisSeverity severity;
  final String title;
  final String evidence;
  final EvidenceSourceType source;
  final bool confirmed;

  const DiagnosisFactor({
    required this.category,
    required this.severity,
    required this.title,
    required this.evidence,
    required this.source,
    this.confirmed = false,
  });
}

/// Practical maintenance action generated strictly from available evidence.
class MaintenanceRecommendation {
  final String title;
  final String description;
  final DiagnosisSeverity priority;
  final EvidenceSourceType source;

  const MaintenanceRecommendation({
    required this.title,
    required this.description,
    required this.priority,
    required this.source,
  });
}

/// Hardware reading aligned by timestamp to nearest Open-Meteo hourly point.
class AlignedPerformancePoint {
  final DateTime timestamp;
  final double? actualPowerW;
  final double? expectedPowerW;
  final double? solarRadiationWm2;
  final double? cloudCoverPct;
  final double? dustLevel;

  const AlignedPerformancePoint({
    required this.timestamp,
    this.actualPowerW,
    this.expectedPowerW,
    this.solarRadiationWm2,
    this.cloudCoverPct,
    this.dustLevel,
  });
}

/// Comparison of verified output before and after a logged panel cleaning event.
class CleaningImpactComparison {
  final DateTime cleaningDate;
  final double avgPowerBeforeW;
  final double avgPowerAfterW;
  final int samplesBefore;
  final int samplesAfter;

  const CleaningImpactComparison({
    required this.cleaningDate,
    required this.avgPowerBeforeW,
    required this.avgPowerAfterW,
    required this.samplesBefore,
    required this.samplesAfter,
  });

  double? get changePct => avgPowerBeforeW > 0
      ? ((avgPowerAfterW - avgPowerBeforeW) / avgPowerBeforeW) * 100.0
      : null;
}

/// Complete output of [SolarDiagnosisEngine.analyze].
class SolarDiagnosisReport {
  final String summaryHeadline;
  final String summaryDetail;

  final double? actualPowerW;
  final double? expectedPowerW;
  final double? performanceRatioPct;
  final double? deviationPct;
  final double? solarRadiationWm2;
  final bool radiationIsFromHardware;
  final double? cloudCoverPct;
  final double? panelTemperatureC;
  final double? ambientTemperatureC;
  final double? humidityPct;
  final double? dustLevel;
  final String dustStatusLabel;
  final String environmentalSummary;
  final List<String> unknownSpecs;

  final List<DiagnosisFactor> factors;
  final List<MaintenanceRecommendation> recommendations;

  final List<AlignedPerformancePoint> dailyPoints;
  final List<AlignedPerformancePoint> weeklyPoints;
  final CleaningImpactComparison? cleaningImpact;

  final bool hardwareAvailable;
  final bool isHardwareSimulated;
  final bool hasUnverifiedElectricalUnits;
  final DateTime evaluatedAt;

  const SolarDiagnosisReport({
    required this.summaryHeadline,
    required this.summaryDetail,
    this.actualPowerW,
    this.expectedPowerW,
    this.performanceRatioPct,
    this.deviationPct,
    this.solarRadiationWm2,
    this.radiationIsFromHardware = false,
    this.cloudCoverPct,
    this.panelTemperatureC,
    this.ambientTemperatureC,
    this.humidityPct,
    this.dustLevel,
    required this.dustStatusLabel,
    required this.environmentalSummary,
    this.unknownSpecs = const <String>[],
    this.factors = const <DiagnosisFactor>[],
    this.recommendations = const <MaintenanceRecommendation>[],
    this.dailyPoints = const <AlignedPerformancePoint>[],
    this.weeklyPoints = const <AlignedPerformancePoint>[],
    this.cleaningImpact,
    required this.hardwareAvailable,
    this.isHardwareSimulated = false,
    this.hasUnverifiedElectricalUnits = false,
    required this.evaluatedAt,
  });
}
