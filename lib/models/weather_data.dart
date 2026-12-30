import 'package:flutter/material.dart';

/// Fixed regional reference coordinates for Hosur, Tamil Nadu, India.
class HosurLocation {
  static const double latitude = 12.735;
  static const double longitude = 77.829;
  static const String displayName = 'Hosur, Tamil Nadu';
  static const String timezone = 'Asia/Kolkata';
}

/// Single hourly weather forecast sample returned by the Open-Meteo Weather API.
class HourlyWeatherPoint {
  final DateTime time;
  final double? temperatureC;
  final double? humidityPct;
  final double? shortwaveRadiationWm2;
  final double? windSpeedKmh;
  final double? precipitationProbabilityPct;
  final double? cloudCoverPct;

  const HourlyWeatherPoint({
    required this.time,
    this.temperatureC,
    this.humidityPct,
    this.shortwaveRadiationWm2,
    this.windSpeedKmh,
    this.precipitationProbabilityPct,
    this.cloudCoverPct,
  });

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        if (temperatureC != null) 'temperature_2m': temperatureC,
        if (humidityPct != null) 'relative_humidity_2m': humidityPct,
        if (shortwaveRadiationWm2 != null)
          'shortwave_radiation': shortwaveRadiationWm2,
        if (windSpeedKmh != null) 'wind_speed_10m': windSpeedKmh,
        if (precipitationProbabilityPct != null)
          'precipitation_probability': precipitationProbabilityPct,
        if (cloudCoverPct != null) 'cloud_cover': cloudCoverPct,
      };

  factory HourlyWeatherPoint.fromJson(Map<String, dynamic> json) {
    final rawTime = json['time'] as String?;
    final parsedTime = rawTime != null ? DateTime.tryParse(rawTime) : null;
    if (parsedTime == null) {
      throw const FormatException('Hourly weather entry missing valid time.');
    }
    return HourlyWeatherPoint(
      time: parsedTime,
      temperatureC: _asDouble(json['temperature_2m']),
      humidityPct: _asDouble(json['relative_humidity_2m']),
      shortwaveRadiationWm2: _asDouble(json['shortwave_radiation']),
      windSpeedKmh: _asDouble(json['wind_speed_10m']),
      precipitationProbabilityPct: _asDouble(json['precipitation_probability']),
      cloudCoverPct: _asDouble(json['cloud_cover']),
    );
  }
}

/// Regional weather-model snapshot from Open-Meteo for Hosur, Tamil Nadu.
///
/// Always kept strictly separate from physical ESP32 hardware sensor readings.
class WeatherSnapshot {
  final double? temperatureC;
  final double? relativeHumidityPct;
  final double? apparentTemperatureC;
  final double? windSpeedKmh;
  final double? windDirectionDeg;
  final double? cloudCoverPct;
  final double? precipitationMm;
  final int? weatherCode;
  final double? shortwaveRadiationWm2;
  final double? uvIndex;

  final double? tempMaxC;
  final double? tempMinC;
  final DateTime? sunrise;
  final DateTime? sunset;
  final double? uvIndexMax;

  final List<HourlyWeatherPoint> hourly;
  final DateTime? observationTime;
  final DateTime fetchedAt;
  final String locationName;
  final double latitude;
  final double longitude;
  final bool isFromCache;

  const WeatherSnapshot({
    this.temperatureC,
    this.relativeHumidityPct,
    this.apparentTemperatureC,
    this.windSpeedKmh,
    this.windDirectionDeg,
    this.cloudCoverPct,
    this.precipitationMm,
    this.weatherCode,
    this.shortwaveRadiationWm2,
    this.uvIndex,
    this.tempMaxC,
    this.tempMinC,
    this.sunrise,
    this.sunset,
    this.uvIndexMax,
    this.hourly = const <HourlyWeatherPoint>[],
    this.observationTime,
    required this.fetchedAt,
    this.locationName = HosurLocation.displayName,
    this.latitude = HosurLocation.latitude,
    this.longitude = HosurLocation.longitude,
    this.isFromCache = false,
  });

  WeatherSnapshot copyWith({bool? isFromCache}) => WeatherSnapshot(
        temperatureC: temperatureC,
        relativeHumidityPct: relativeHumidityPct,
        apparentTemperatureC: apparentTemperatureC,
        windSpeedKmh: windSpeedKmh,
        windDirectionDeg: windDirectionDeg,
        cloudCoverPct: cloudCoverPct,
        precipitationMm: precipitationMm,
        weatherCode: weatherCode,
        shortwaveRadiationWm2: shortwaveRadiationWm2,
        uvIndex: uvIndex,
        tempMaxC: tempMaxC,
        tempMinC: tempMinC,
        sunrise: sunrise,
        sunset: sunset,
        uvIndexMax: uvIndexMax,
        hourly: hourly,
        observationTime: observationTime,
        fetchedAt: fetchedAt,
        locationName: locationName,
        latitude: latitude,
        longitude: longitude,
        isFromCache: isFromCache ?? this.isFromCache,
      );

  /// Human-readable WMO weather interpretation label.
  String get conditionLabel => weatherConditionFromWmo(weatherCode);

  /// Material icon matching the WMO weather interpretation code.
  IconData get conditionIcon => weatherIconFromWmo(weatherCode);

  /// 8-point compass direction (e.g. `E`, `NE`, `SW`) or `'Unavailable'`.
  String get windDirectionLabel => formatWindDirection(windDirectionDeg);

  /// Returns hourly points spanning [start, start + hours].
  List<HourlyWeatherPoint> upcomingHours({DateTime? from, int count = 24}) {
    if (hourly.isEmpty) return const <HourlyWeatherPoint>[];
    final ref = from ?? observationTime ?? fetchedAt;
    final startIdx = hourly.indexWhere(
      (p) => !p.time.isBefore(ref.subtract(const Duration(minutes: 45))),
    );
    final idx = startIdx < 0 ? 0 : startIdx;
    return hourly.skip(idx).take(count).toList(growable: false);
  }

  /// Parses the official Open-Meteo `/v1/forecast` JSON response.
  factory WeatherSnapshot.fromOpenMeteoJson(
    Map<String, dynamic> json, {
    DateTime? fetchedAt,
    String locationName = HosurLocation.displayName,
  }) {
    final current = json['current'] is Map
        ? Map<String, dynamic>.from(json['current'] as Map)
        : const <String, dynamic>{};
    final daily = json['daily'] is Map
        ? Map<String, dynamic>.from(json['daily'] as Map)
        : const <String, dynamic>{};
    final hourlyMap = json['hourly'] is Map
        ? Map<String, dynamic>.from(json['hourly'] as Map)
        : const <String, dynamic>{};

    final times = _asList(hourlyMap['time']);
    final temps = _asList(hourlyMap['temperature_2m']);
    final hums = _asList(hourlyMap['relative_humidity_2m']);
    final rads = _asList(hourlyMap['shortwave_radiation']);
    final winds = _asList(hourlyMap['wind_speed_10m']);
    final precipProbs = _asList(hourlyMap['precipitation_probability']);
    final clouds = _asList(hourlyMap['cloud_cover']);

    final hourlyPoints = <HourlyWeatherPoint>[];
    for (var i = 0; i < times.length; i++) {
      final rawTime = times[i];
      if (rawTime is! String) continue;
      final dt = DateTime.tryParse(rawTime);
      if (dt == null) continue;
      hourlyPoints.add(
        HourlyWeatherPoint(
          time: dt,
          temperatureC: _atDouble(temps, i),
          humidityPct: _atDouble(hums, i),
          shortwaveRadiationWm2: _atDouble(rads, i),
          windSpeedKmh: _atDouble(winds, i),
          precipitationProbabilityPct: _atDouble(precipProbs, i),
          cloudCoverPct: _atDouble(clouds, i),
        ),
      );
    }

    final rawObsTime = current['time'];
    final obsTime = rawObsTime is String ? DateTime.tryParse(rawObsTime) : null;

    return WeatherSnapshot(
      temperatureC: _asDouble(current['temperature_2m']),
      relativeHumidityPct: _asDouble(current['relative_humidity_2m']),
      apparentTemperatureC: _asDouble(current['apparent_temperature']),
      windSpeedKmh: _asDouble(current['wind_speed_10m']),
      windDirectionDeg: _asDouble(current['wind_direction_10m']),
      cloudCoverPct: _asDouble(current['cloud_cover']),
      precipitationMm: _asDouble(current['precipitation']),
      weatherCode: _asInt(current['weather_code']),
      shortwaveRadiationWm2: _asDouble(current['shortwave_radiation']),
      uvIndex: _asDouble(current['uv_index']),
      tempMaxC: _atDouble(_asList(daily['temperature_2m_max']), 0),
      tempMinC: _atDouble(_asList(daily['temperature_2m_min']), 0),
      sunrise: _atDateTime(_asList(daily['sunrise']), 0),
      sunset: _atDateTime(_asList(daily['sunset']), 0),
      uvIndexMax: _atDouble(_asList(daily['uv_index_max']), 0),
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
          if (temperatureC != null) 'temperature_2m': temperatureC,
          if (relativeHumidityPct != null)
            'relative_humidity_2m': relativeHumidityPct,
          if (apparentTemperatureC != null)
            'apparent_temperature': apparentTemperatureC,
          if (windSpeedKmh != null) 'wind_speed_10m': windSpeedKmh,
          if (windDirectionDeg != null) 'wind_direction_10m': windDirectionDeg,
          if (cloudCoverPct != null) 'cloud_cover': cloudCoverPct,
          if (precipitationMm != null) 'precipitation': precipitationMm,
          if (weatherCode != null) 'weather_code': weatherCode,
          if (shortwaveRadiationWm2 != null)
            'shortwave_radiation': shortwaveRadiationWm2,
          if (uvIndex != null) 'uv_index': uvIndex,
        },
        'daily': {
          if (tempMaxC != null) 'temperature_2m_max': tempMaxC,
          if (tempMinC != null) 'temperature_2m_min': tempMinC,
          if (sunrise != null) 'sunrise': sunrise!.toIso8601String(),
          if (sunset != null) 'sunset': sunset!.toIso8601String(),
          if (uvIndexMax != null) 'uv_index_max': uvIndexMax,
        },
        'hourly': hourly.map((p) => p.toJson()).toList(growable: false),
      };

  factory WeatherSnapshot.fromCacheJson(Map<String, dynamic> json) {
    final current = json['current'] is Map
        ? Map<String, dynamic>.from(json['current'] as Map)
        : const <String, dynamic>{};
    final daily = json['daily'] is Map
        ? Map<String, dynamic>.from(json['daily'] as Map)
        : const <String, dynamic>{};
    final rawHourly = json['hourly'] is List ? json['hourly'] as List : const [];
    final hourly = <HourlyWeatherPoint>[];
    for (final entry in rawHourly) {
      if (entry is Map) {
        try {
          hourly.add(
            HourlyWeatherPoint.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
    }
    final fetchedRaw = json['fetched_at'] as String?;
    final obsRaw = json['observation_time'] as String?;
    final sunriseRaw = daily['sunrise'] as String?;
    final sunsetRaw = daily['sunset'] as String?;

    return WeatherSnapshot(
      temperatureC: _asDouble(current['temperature_2m']),
      relativeHumidityPct: _asDouble(current['relative_humidity_2m']),
      apparentTemperatureC: _asDouble(current['apparent_temperature']),
      windSpeedKmh: _asDouble(current['wind_speed_10m']),
      windDirectionDeg: _asDouble(current['wind_direction_10m']),
      cloudCoverPct: _asDouble(current['cloud_cover']),
      precipitationMm: _asDouble(current['precipitation']),
      weatherCode: _asInt(current['weather_code']),
      shortwaveRadiationWm2: _asDouble(current['shortwave_radiation']),
      uvIndex: _asDouble(current['uv_index']),
      tempMaxC: _asDouble(daily['temperature_2m_max']),
      tempMinC: _asDouble(daily['temperature_2m_min']),
      sunrise: sunriseRaw != null ? DateTime.tryParse(sunriseRaw) : null,
      sunset: sunsetRaw != null ? DateTime.tryParse(sunsetRaw) : null,
      uvIndexMax: _asDouble(daily['uv_index_max']),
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

String weatherConditionFromWmo(int? code) {
  if (code == null) return 'Unknown';
  switch (code) {
    case 0:
      return 'Clear sky';
    case 1:
      return 'Mainly clear';
    case 2:
      return 'Partly cloudy';
    case 3:
      return 'Overcast';
    case 45:
    case 48:
      return 'Foggy';
    case 51:
      return 'Light drizzle';
    case 53:
      return 'Moderate drizzle';
    case 55:
      return 'Dense drizzle';
    case 56:
    case 57:
      return 'Freezing drizzle';
    case 61:
      return 'Slight rain';
    case 63:
      return 'Moderate rain';
    case 65:
      return 'Heavy rain';
    case 66:
    case 67:
      return 'Freezing rain';
    case 71:
    case 73:
    case 75:
    case 77:
      return 'Snow';
    case 80:
      return 'Slight rain showers';
    case 81:
      return 'Moderate rain showers';
    case 82:
      return 'Violent rain showers';
    case 85:
    case 86:
      return 'Snow showers';
    case 95:
      return 'Thunderstorm';
    case 96:
    case 99:
      return 'Thunderstorm with hail';
    default:
      return 'Cloudy (WMO $code)';
  }
}

IconData weatherIconFromWmo(int? code) {
  if (code == null) return Icons.cloud_outlined;
  if (code == 0 || code == 1) return Icons.wb_sunny_rounded;
  if (code == 2) return Icons.wb_cloudy_rounded;
  if (code == 3) return Icons.cloud_rounded;
  if (code == 45 || code == 48) return Icons.foggy;
  if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) {
    return Icons.grain_rounded;
  }
  if (code >= 95) return Icons.thunderstorm_rounded;
  return Icons.cloud_outlined;
}

String formatWindDirection(double? degrees) {
  if (degrees == null || !degrees.isFinite) return 'Unavailable';
  const directions = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  final normalized = ((degrees % 360) + 360) % 360;
  final index = ((normalized + 22.5) / 45.0).floor() % 8;
  return '$normalized°'.isNotEmpty
      ? '${directions[index]} (${normalized.round()}°)'
      : directions[index];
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

int? _asInt(dynamic raw) {
  if (raw == null || raw is bool) return null;
  if (raw is int) return raw;
  if (raw is num && raw.isFinite) return raw.round();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

double? _atDouble(List<dynamic> list, int index) =>
    index >= 0 && index < list.length ? _asDouble(list[index]) : null;

DateTime? _atDateTime(List<dynamic> list, int index) {
  if (index < 0 || index >= list.length) return null;
  final raw = list[index];
  return raw is String ? DateTime.tryParse(raw) : null;
}
