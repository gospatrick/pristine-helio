import 'dart:convert';

import '../models/air_quality_data.dart';
import '../models/weather_data.dart';
import 'open_meteo_weather_service.dart';
import 'platform_http.dart';

/// Separate client interface for the Open-Meteo Air Quality API.
/// Non-commercial usage does not require an API key.
abstract class OpenMeteoAirQualityService {
  Future<AirQualitySnapshot> fetchAirQuality({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  });
}

class HttpOpenMeteoAirQualityService implements OpenMeteoAirQualityService {
  static const String baseUrl =
      'https://air-quality-api.open-meteo.com/v1/air-quality';
  final Duration timeout;

  const HttpOpenMeteoAirQualityService({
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
          'pm10',
          'pm2_5',
          'carbon_monoxide',
          'nitrogen_dioxide',
          'sulphur_dioxide',
          'ozone',
          'us_aqi',
          'european_aqi',
        ].join(','),
        'hourly': [
          'pm10',
          'pm2_5',
          'carbon_monoxide',
          'nitrogen_dioxide',
          'sulphur_dioxide',
          'ozone',
          'us_aqi',
          'european_aqi',
        ].join(','),
        'timezone': HosurLocation.timezone,
        'forecast_days': '2',
      },
    );
  }

  @override
  Future<AirQualitySnapshot> fetchAirQuality({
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
          'Open-Meteo Air Quality API returned HTTP ${resp.statusCode}.',
        );
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) {
        throw const OpenMeteoException(
          'Open-Meteo Air Quality API returned an unexpected payload.',
        );
      }
      return AirQualitySnapshot.fromOpenMeteoJson(
        Map<String, dynamic>.from(decoded),
        locationName: locationName,
      );
    } on OpenMeteoException {
      rethrow;
    } on PlatformHttpException catch (e) {
      throw OpenMeteoException(
        e.isTimeout
            ? 'Open-Meteo Air Quality API request timed out.'
            : 'Unable to reach Open-Meteo Air Quality API (${e.message}).',
        isTimeout: e.isTimeout,
        isNetworkError: e.isNetworkError,
      );
    } catch (e) {
      throw OpenMeteoException(
        'Failed to parse Open-Meteo air quality data: $e',
      );
    }
  }
}
