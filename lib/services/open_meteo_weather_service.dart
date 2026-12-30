import 'dart:convert';

import '../models/weather_data.dart';
import 'platform_http.dart';

class OpenMeteoException implements Exception {
  final String message;
  final bool isTimeout;
  final bool isNetworkError;

  const OpenMeteoException(
    this.message, {
    this.isTimeout = false,
    this.isNetworkError = false,
  });

  @override
  String toString() => 'OpenMeteoException: $message';
}

/// Separate client interface for the Open-Meteo Weather Forecast API.
/// Non-commercial usage does not require an API key.
abstract class OpenMeteoWeatherService {
  Future<WeatherSnapshot> fetchWeather({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  });
}

class HttpOpenMeteoWeatherService implements OpenMeteoWeatherService {
  static const String baseUrl = 'https://api.open-meteo.com/v1/forecast';
  final Duration timeout;

  const HttpOpenMeteoWeatherService({
    this.timeout = const Duration(seconds: 10),
  });

  static Uri buildUri({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
  }) {
    return Uri.parse(baseUrl).replace(
      queryParameters: {
        'latitude': latitude.toStringAsFixed(3),
        'longitude': longitude.toStringAsFixed(3),
        'current': [
          'temperature_2m',
          'relative_humidity_2m',
          'apparent_temperature',
          'wind_speed_10m',
          'wind_direction_10m',
          'cloud_cover',
          'precipitation',
          'weather_code',
          'shortwave_radiation',
          'uv_index',
        ].join(','),
        'hourly': [
          'temperature_2m',
          'relative_humidity_2m',
          'shortwave_radiation',
          'wind_speed_10m',
          'precipitation_probability',
          'cloud_cover',
        ].join(','),
        'daily': [
          'temperature_2m_max',
          'temperature_2m_min',
          'sunrise',
          'sunset',
          'uv_index_max',
        ].join(','),
        'timezone': HosurLocation.timezone,
        'forecast_days': '2',
      },
    );
  }

  @override
  Future<WeatherSnapshot> fetchWeather({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  }) async {
    final uri = buildUri(latitude: latitude, longitude: longitude);
    try {
      final resp = await performPlatformHttp(
        method: 'GET',
        uri: uri,
        headers: const {'Accept': 'application/json'},
        timeout: timeout,
      );
      if (resp.statusCode != 200) {
        throw OpenMeteoException(
          'Open-Meteo Weather API returned HTTP ${resp.statusCode}.',
        );
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) {
        throw const OpenMeteoException(
          'Open-Meteo Weather API returned an unexpected payload.',
        );
      }
      return WeatherSnapshot.fromOpenMeteoJson(
        Map<String, dynamic>.from(decoded),
        locationName: locationName,
      );
    } on OpenMeteoException {
      rethrow;
    } on PlatformHttpException catch (e) {
      throw OpenMeteoException(
        e.isTimeout
            ? 'Open-Meteo Weather API request timed out.'
            : 'Unable to reach Open-Meteo Weather API (${e.message}).',
        isTimeout: e.isTimeout,
        isNetworkError: e.isNetworkError,
      );
    } catch (e) {
      throw OpenMeteoException('Failed to parse Open-Meteo weather data: $e');
    }
  }
}
