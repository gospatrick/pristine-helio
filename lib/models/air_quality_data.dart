import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'weather_data.dart';

/// Supported Open-Meteo Air Quality Index standards.
///
/// NOTE: Neither US AQI nor European AQI is India's official CPCB AQI.
enum AqiStandard {
  usAqi,
  europeanAqi;

  String get label {
    switch (this) {
      case AqiStandard.usAqi:
        return 'US AQI';
      case AqiStandard.europeanAqi:
        return 'European AQI';
    }
  }

  String get shortLabel {
    switch (this) {
      case AqiStandard.usAqi:
        return 'US';
      case AqiStandard.europeanAqi:
        return 'EU';
    }
  }

  String get scaleRange {
    switch (this) {
      case AqiStandard.usAqi:
        return '0–500 (US EPA scale)';
      case AqiStandard.europeanAqi:
        return '0–100+ (EEA scale)';
    }
  }
}

/// Colour-coded interpretation for an AQI reading (strictly no burgundy/gold).
class AqiClassification {
  final String categoryLabel;
  final String summaryBand; // 'Good' | 'Moderate' | 'Poor' | 'Unavailable'
  final String explanation;
  final Color color;

  const AqiClassification({
    required this.categoryLabel,
    required this.summaryBand,
    required this.explanation,
    required this.color,
  });
}

/// Single hourly air-quality estimate from Open-Meteo Air Quality API.
class HourlyAirQualityPoint {
  final DateTime time;
  final double? pm25;
  final double? pm10;
  final double? co;
  final double? no2;
  final double? so2;
  final double? o3;
  final double? usAqi;
  final double? europeanAqi;

  const HourlyAirQualityPoint({
    required this.time,
    this.pm25,
    this.pm10,
    this.co,
    this.no2,
    this.so2,
    this.o3,
    this.usAqi,
    this.europeanAqi,
  });

  double? aqiFor(AqiStandard standard) =>
      standard == AqiStandard.usAqi ? usAqi : europeanAqi;

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        if (pm25 != null) 'pm2_5': pm25,
        if (pm10 != null) 'pm10': pm10,
        if (co != null) 'carbon_monoxide': co,
        if (no2 != null) 'nitrogen_dioxide': no2,
        if (so2 != null) 'sulphur_dioxide': so2,
        if (o3 != null) 'ozone': o3,
        if (usAqi != null) 'us_aqi': usAqi,
        if (europeanAqi != null) 'european_aqi': europeanAqi,
      };

  factory HourlyAirQualityPoint.fromJson(Map<String, dynamic> json) {
    final rawTime = json['time'] as String?;
    final parsed = rawTime != null ? DateTime.tryParse(rawTime) : null;
    if (parsed == null) {
      throw const FormatException('Hourly AQI point missing valid time.');
    }
    return HourlyAirQualityPoint(
      time: parsed,
      pm25: _asDouble(json['pm2_5']),
      pm10: _asDouble(json['pm10']),
      co: _asDouble(json['carbon_monoxide']),
      no2: _asDouble(json['nitrogen_dioxide']),
      so2: _asDouble(json['sulphur_dioxide']),
      o3: _asDouble(json['ozone']),
      usAqi: _asDouble(json['us_aqi']),
      europeanAqi: _asDouble(json['european_aqi']),
    );
  }
}

/// Regional model-based air quality snapshot from Open-Meteo for Hosur.
class AirQualitySnapshot {
  final double? pm25;
  final double? pm10;
  final double? co;
  final double? no2;
  final double? so2;
  final double? o3;
  final double? usAqi;
  final double? europeanAqi;

  final List<HourlyAirQualityPoint> hourly;
  final DateTime? observationTime;
  final DateTime fetchedAt;
  final String locationName;
  final double latitude;
  final double longitude;
  final bool isFromCache;

  const AirQualitySnapshot({
    this.pm25,
    this.pm10,
    this.co,
    this.no2,
    this.so2,
    this.o3,
    this.usAqi,
    this.europeanAqi,
    this.hourly = const <HourlyAirQualityPoint>[],
    this.observationTime,
    required this.fetchedAt,
    this.locationName = HosurLocation.displayName,
    this.latitude = HosurLocation.latitude,
    this.longitude = HosurLocation.longitude,
    this.isFromCache = false,
  });

  AirQualitySnapshot copyWith({bool? isFromCache}) => AirQualitySnapshot(
        pm25: pm25,
        pm10: pm10,
        co: co,
        no2: no2,
        so2: so2,
        o3: o3,
        usAqi: usAqi,
        europeanAqi: europeanAqi,
        hourly: hourly,
        observationTime: observationTime,
        fetchedAt: fetchedAt,
        locationName: locationName,
        latitude: latitude,
        longitude: longitude,
        isFromCache: isFromCache ?? this.isFromCache,
      );

  double? aqiFor(AqiStandard standard) =>
      standard == AqiStandard.usAqi ? usAqi : europeanAqi;

  AqiClassification classify(AqiStandard standard) =>
      standard == AqiStandard.usAqi
          ? classifyUsAqi(usAqi)
          : classifyEuropeanAqi(europeanAqi);

  List<HourlyAirQualityPoint> upcomingHours({DateTime? from, int count = 24}) {
    if (hourly.isEmpty) return const <HourlyAirQualityPoint>[];
    final ref = from ?? observationTime ?? fetchedAt;
    final startIdx = hourly.indexWhere(
      (p) => !p.time.isBefore(ref.subtract(const Duration(minutes: 45))),
    );
    final idx = startIdx < 0 ? 0 : startIdx;
    return hourly.skip(idx).take(count).toList(growable: false);
  }

  /// Generates a concise forecast trend summary for the next 12 hours.
  String forecastTrendSummary(AqiStandard standard) {
    final slice = upcomingHours(count: 12);
    final values = slice
        .map((p) => p.aqiFor(standard))
        .whereType<double>()
        .toList(growable: false);
    if (values.length < 3) {
      return 'Insufficient hourly ${standard.label} forecast points to determine a trend.';
    }
    final first = values.first;
    final last = values.last;
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final delta = last - first;
    if (delta >= 6) {
      return '${standard.label} is forecast to rise over the next 12 hours (range ${minV.round()}–${maxV.round()}).';
    }
    if (delta <= -6) {
      return '${standard.label} is forecast to improve over the next 12 hours (range ${minV.round()}–${maxV.round()}).';
    }
    return '${standard.label} is forecast to remain relatively steady over the next 12 hours (range ${minV.round()}–${maxV.round()}).';
  }

  factory AirQualitySnapshot.fromOpenMeteoJson(
    Map<String, dynamic> json, {
    DateTime? fetchedAt,
    String locationName = HosurLocation.displayName,
  }) {
    final current = json['current'] is Map
        ? Map<String, dynamic>.from(json['current'] as Map)
        : const <String, dynamic>{};
    final hourlyMap = json['hourly'] is Map
        ? Map<String, dynamic>.from(json['hourly'] as Map)
        : const <String, dynamic>{};

    final times = _asList(hourlyMap['time']);
    final pm25s = _asList(hourlyMap['pm2_5']);
    final pm10s = _asList(hourlyMap['pm10']);
    final cos = _asList(hourlyMap['carbon_monoxide']);
    final no2s = _asList(hourlyMap['nitrogen_dioxide']);
    final so2s = _asList(hourlyMap['sulphur_dioxide']);
    final o3s = _asList(hourlyMap['ozone']);
    final usAqis = _asList(hourlyMap['us_aqi']);
    final euAqis = _asList(hourlyMap['european_aqi']);

    final hourlyPoints = <HourlyAirQualityPoint>[];
    for (var i = 0; i < times.length; i++) {
      final rawTime = times[i];
      if (rawTime is! String) continue;
      final dt = DateTime.tryParse(rawTime);
      if (dt == null) continue;
      hourlyPoints.add(
        HourlyAirQualityPoint(
          time: dt,
          pm25: _atDouble(pm25s, i),
          pm10: _atDouble(pm10s, i),
          co: _atDouble(cos, i),
          no2: _atDouble(no2s, i),
          so2: _atDouble(so2s, i),
          o3: _atDouble(o3s, i),
          usAqi: _atDouble(usAqis, i),
          europeanAqi: _atDouble(euAqis, i),
        ),
      );
    }

    final rawObsTime = current['time'];
    final obsTime = rawObsTime is String ? DateTime.tryParse(rawObsTime) : null;

    return AirQualitySnapshot(
      pm25: _asDouble(current['pm2_5']),
      pm10: _asDouble(current['pm10']),
      co: _asDouble(current['carbon_monoxide']),
      no2: _asDouble(current['nitrogen_dioxide']),
      so2: _asDouble(current['sulphur_dioxide']),
      o3: _asDouble(current['ozone']),
      usAqi: _asDouble(current['us_aqi']),
      europeanAqi: _asDouble(current['european_aqi']),
      hourly: hourlyPoints,
      observationTime: obsTime,
      fetchedAt: fetchedAt ?? DateTime.now(),
      locationName: locationName,
      latitude: _asDouble(json['latitude']) ?? HosurLocation.latitude,
      longitude: _asDouble(json['longitude']) ?? HosurLocation.longitude,
    );
  }

  Map<String, dynamic> toCacheJson() => {
        'location_name': locationName,
        'latitude': latitude,
        'longitude': longitude,
        'fetched_at': fetchedAt.toIso8601String(),
        if (observationTime != null)
          'observation_time': observationTime!.toIso8601String(),
        'current': {
          if (pm25 != null) 'pm2_5': pm25,
          if (pm10 != null) 'pm10': pm10,
          if (co != null) 'carbon_monoxide': co,
          if (no2 != null) 'nitrogen_dioxide': no2,
          if (so2 != null) 'sulphur_dioxide': so2,
          if (o3 != null) 'ozone': o3,
          if (usAqi != null) 'us_aqi': usAqi,
          if (europeanAqi != null) 'european_aqi': europeanAqi,
        },
        'hourly': hourly.map((p) => p.toJson()).toList(growable: false),
      };

  factory AirQualitySnapshot.fromCacheJson(Map<String, dynamic> json) {
    final current = json['current'] is Map
        ? Map<String, dynamic>.from(json['current'] as Map)
        : const <String, dynamic>{};
    final rawHourly = json['hourly'] is List ? json['hourly'] as List : const [];
    final hourly = <HourlyAirQualityPoint>[];
    for (final entry in rawHourly) {
      if (entry is Map) {
        try {
          hourly.add(
            HourlyAirQualityPoint.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
    }
    final fetchedRaw = json['fetched_at'] as String?;
    final obsRaw = json['observation_time'] as String?;

    return AirQualitySnapshot(
      pm25: _asDouble(current['pm2_5']),
      pm10: _asDouble(current['pm10']),
      co: _asDouble(current['carbon_monoxide']),
      no2: _asDouble(current['nitrogen_dioxide']),
      so2: _asDouble(current['sulphur_dioxide']),
      o3: _asDouble(current['ozone']),
      usAqi: _asDouble(current['us_aqi']),
      europeanAqi: _asDouble(current['european_aqi']),
      hourly: hourly,
      observationTime: obsRaw != null ? DateTime.tryParse(obsRaw) : null,
      fetchedAt: (fetchedRaw != null ? DateTime.tryParse(fetchedRaw) : null) ??
          DateTime.now(),
      locationName:
          (json['location_name'] as String?) ?? HosurLocation.displayName,
      latitude: _asDouble(json['latitude']) ?? HosurLocation.latitude,
      longitude: _asDouble(json['longitude']) ?? HosurLocation.longitude,
      isFromCache: true,
    );
  }
}

AqiClassification classifyUsAqi(double? value) {
  if (value == null || !value.isFinite) {
    return const AqiClassification(
      categoryLabel: 'Unavailable',
      summaryBand: 'Unavailable',
      explanation: 'No US AQI value is currently available.',
      color: AppTheme.sageGrey,
    );
  }
  if (value <= 50) {
    return const AqiClassification(
      categoryLabel: 'Good',
      summaryBand: 'Good',
      explanation:
          'Estimated air quality is satisfactory with minimal atmospheric particulate load.',
      color: Color(0xFF2E6F52),
    );
  }
  if (value <= 100) {
    return const AqiClassification(
      categoryLabel: 'Moderate',
      summaryBand: 'Moderate',
      explanation:
          'Air quality is acceptable; unusually sensitive individuals may notice mild particulate levels.',
      color: Color(0xFF2B6F8A),
    );
  }
  if (value <= 150) {
    return const AqiClassification(
      categoryLabel: 'Unhealthy for Sensitive Groups',
      summaryBand: 'Poor',
      explanation:
          'Elevated particulate or ozone levels may affect sensitive groups and gradually increase panel dust settling.',
      color: Color(0xFFE67E22),
    );
  }
  if (value <= 200) {
    return const AqiClassification(
      categoryLabel: 'Unhealthy',
      summaryBand: 'Poor',
      explanation:
          'High pollutant levels estimated. Consider reducing prolonged outdoor exposure and checking panels for dust buildup.',
      color: Color(0xFFC62828),
    );
  }
  return AqiClassification(
    categoryLabel: value <= 300 ? 'Very Unhealthy' : 'Hazardous',
    summaryBand: 'Poor',
    explanation:
        'Very high regional pollutant concentrations estimated by Open-Meteo atmospheric model.',
    color: const Color(0xFF6A1B9A),
  );
}

AqiClassification classifyEuropeanAqi(double? value) {
  if (value == null || !value.isFinite) {
    return const AqiClassification(
      categoryLabel: 'Unavailable',
      summaryBand: 'Unavailable',
      explanation: 'No European AQI value is currently available.',
      color: AppTheme.sageGrey,
    );
  }
  if (value <= 20) {
    return const AqiClassification(
      categoryLabel: 'Good',
      summaryBand: 'Good',
      explanation:
          'Low atmospheric pollutant concentration under the European Environment Agency index.',
      color: Color(0xFF2E6F52),
    );
  }
  if (value <= 40) {
    return const AqiClassification(
      categoryLabel: 'Fair',
      summaryBand: 'Good',
      explanation:
          'Air quality is fair with relatively low particulate and trace-gas estimates.',
      color: Color(0xFF2B6F8A),
    );
  }
  if (value <= 60) {
    return const AqiClassification(
      categoryLabel: 'Moderate',
      summaryBand: 'Moderate',
      explanation:
          'Moderate pollutant concentrations; regional dust or trace gases are elevated.',
      color: Color(0xFF34516D),
    );
  }
  if (value <= 80) {
    return const AqiClassification(
      categoryLabel: 'Poor',
      summaryBand: 'Poor',
      explanation:
          'Poor air quality estimated under the European AQI scale.',
      color: Color(0xFFE67E22),
    );
  }
  return AqiClassification(
    categoryLabel: value <= 100 ? 'Very Poor' : 'Extremely Poor',
    summaryBand: 'Poor',
    explanation:
        'Very poor air quality estimated by the regional atmospheric model.',
    color: const Color(0xFFC62828),
  );
}

List<dynamic> _asList(dynamic raw) => raw is List ? raw : const <dynamic>[];

double? _asDouble(dynamic raw) {
  if (raw == null || raw is bool) return null;
  double? val;
  if (raw is num) {
    val = raw.toDouble();
  } else if (raw is String) {
    val = double.tryParse(raw.trim());
  }
  return (val != null && val.isFinite) ? val : null;
}

double? _atDouble(List<dynamic> list, int index) =>
    index >= 0 && index < list.length ? _asDouble(list[index]) : null;
