import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pristine_helio/core/chart_axis_helper.dart';
import 'package:pristine_helio/core/solar_standards.dart';
import 'package:pristine_helio/core/theme.dart';
import 'package:pristine_helio/models/air_quality_data.dart';
import 'package:pristine_helio/models/weather_data.dart';
import 'package:pristine_helio/providers/air_quality_provider.dart';
import 'package:pristine_helio/providers/weather_provider.dart';
import 'package:pristine_helio/screens/air_quality_screen.dart';
import 'package:pristine_helio/services/open_meteo_air_quality_service.dart';
import 'package:pristine_helio/services/open_meteo_weather_service.dart';
import 'package:pristine_helio/widgets/cleaning_recommendation_card.dart';
import 'package:pristine_helio/widgets/cloud_coverage_card.dart';
import 'package:pristine_helio/widgets/service_technician_banner.dart';

class _StubWeatherService implements OpenMeteoWeatherService {
  WeatherSnapshot? next;
  @override
  Future<WeatherSnapshot> fetchWeather({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  }) async {
    if (next == null) throw Exception('no data');
    return next!;
  }
}

class _StubAqService implements OpenMeteoAirQualityService {
  AirQualitySnapshot? next;
  @override
  Future<AirQualitySnapshot> fetchAirQuality({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  }) async {
    if (next == null) throw Exception('no data');
    return next!;
  }
}

WeatherSnapshot _weatherWithClouds(double? clouds) => WeatherSnapshot(
      locationName: 'Hosur, Tamil Nadu',
      latitude: 12.735,
      longitude: 77.829,
      fetchedAt: DateTime(2026, 12, 30, 10, 0),
      temperatureC: 28.0,
      relativeHumidityPct: 55.0,
      apparentTemperatureC: 29.0,
      windSpeedKmh: 8.5,
      windDirectionDeg: 180.0,
      cloudCoverPct: clouds,
      precipitationMm: 0.0,
      weatherCode: 1,
      shortwaveRadiationWm2: 520.0,
      uvIndex: 5.0,
      tempMaxC: 31.0,
      tempMinC: 20.0,
      sunrise: DateTime(2026, 12, 30, 6, 30),
      sunset: DateTime(2026, 12, 30, 18, 0),
      uvIndexMax: 8.0,
      hourly: const [],
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SolarVoltageStandard (12 V nominal)', () {
    test('compares null, below, near, and above 12 V without mutating reading', () {
      expect(SolarVoltageStandard.nominalVoltageV, 12.0);
      expect(SolarVoltageStandard.label, 'Nominal voltage: 12 V');
      expect(SolarVoltageStandard.compare(null), VoltageComparisonStatus.unavailable);
      expect(SolarVoltageStandard.compare(9.8), VoltageComparisonStatus.belowStandard);
      expect(SolarVoltageStandard.compare(12.0), VoltageComparisonStatus.nearStandard);
      expect(SolarVoltageStandard.compare(13.2), VoltageComparisonStatus.nearStandard);
      expect(SolarVoltageStandard.compare(14.5), VoltageComparisonStatus.aboveStandard);
      expect(SolarVoltageStandard.statusText(VoltageComparisonStatus.belowStandard), 'Below standard');
      expect(SolarVoltageStandard.statusText(VoltageComparisonStatus.nearStandard), 'Near standard');
      expect(SolarVoltageStandard.statusText(VoltageComparisonStatus.aboveStandard), 'Above standard');
    });
  });

  group('NiceAxisRange', () {
    test('computes clean non-overlapping integer intervals', () {
      final range = NiceAxisRange.compute([11.2, 13.4, 18.7, 22.1]);
      expect(range.minY, 0);
      expect(range.maxY, greaterThanOrEqualTo(22.1));
      expect(range.interval % 1, 0);
      expect(NiceAxisRange.formatLabel(12.0, suffix: ' V'), '12 V');
      expect(NiceAxisRange.formatLabel(12.5), '12.5');
    });

    test('handles empty values safely', () {
      final range = NiceAxisRange.compute(const []);
      expect(range.minY, 0);
      expect(range.maxY, greaterThan(0));
      expect(range.interval, greaterThan(0));
    });
  });

  group('CleaningRecommendationCard plain-language logic', () {
    test('returns insufficient data headline when disconnected', () {
      final r = CleaningRecommendationCard.evaluate(
        panelPowerKw: null,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 2,
        isEsp32Connected: false,
        activeChannels: 0,
      );
      expect(r.simpleHeadline, 'Not enough data to make a recommendation.');
      expect(r.label, 'INSUFFICIENT DATA');
    });

    test('blames clouds rather than dirt under heavy cloud cover', () {
      final r = CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.2,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 16,
        isEsp32Connected: true,
        activeChannels: 4,
        panelVoltage: 11.8,
        panelCurrent: 16.9,
        irradianceWm2: 800,
        cloudCoverPct: 82,
      );
      expect(r.simpleHeadline, 'Clouds may be reducing sunlight.');
      expect(r.status, CleaningStatus.monitoring);
    });

    test('returns normal performance headline when output matches sunlight', () {
      final r = CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.8,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 3,
        isEsp32Connected: true,
        activeChannels: 4,
        panelVoltage: 12.2,
        panelCurrent: 65.5,
        irradianceWm2: 900,
        cloudCoverPct: 10,
      );
      expect(r.simpleHeadline, 'Panel performance looks normal.');
      expect(r.label, 'CLEANING NOT REQUIRED');
    });

    test('recommends cleaning when physical dust sensor is high', () {
      final r = CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.3,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 10,
        isEsp32Connected: true,
        activeChannels: 5,
        dustLevel: 92,
      );
      expect(r.simpleHeadline, 'Cleaning may be needed.');
      expect(r.label, 'CLEANING REQUIRED');
    });

    testWidgets('shows Dust information is unavailable when no dust sensor exists',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: CleaningRecommendationCard(
                panelPowerKw: null,
                ratedCapacityKwp: 1.0,
                daysSinceCleaned: 2,
                isEsp32Connected: false,
                activeChannels: 0,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Dust information is unavailable.'), findsOneWidget);
      expect(
        find.text('Not enough data to make a recommendation.'),
        findsOneWidget,
      );
    });
  });

  group('CloudCoverageCard', () {
    testWidgets('displays real cloud coverage and explanation', (tester) async {
      final svc = _StubWeatherService()..next = _weatherWithClouds(64);
      final wp = WeatherProvider(service: svc, autoFetch: false);
      addTearDown(wp.dispose);
      await wp.refresh();

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: wp,
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const Scaffold(body: CloudCoverageCard()),
          ),
        ),
      );

      expect(find.text('CLOUD COVERAGE'), findsOneWidget);
      expect(find.text('64%'), findsOneWidget);
      expect(
        find.text('More clouds can mean less sunlight reaches your solar panel.'),
        findsOneWidget,
      );
    });

    testWidgets('displays Not available when cloud cover is missing', (tester) async {
      final svc = _StubWeatherService()..next = _weatherWithClouds(null);
      final wp = WeatherProvider(service: svc, autoFetch: false);
      addTearDown(wp.dispose);
      await wp.refresh();

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: wp,
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const Scaffold(body: CloudCoverageCard()),
          ),
        ),
      );

      expect(find.text('Not available'), findsOneWidget);
    });
  });

  group('AirQualityScreen missing values', () {
    testWidgets('shows Not available for missing pollutants and no AQI chart',
        (tester) async {
      final svc = _StubAqService()
        ..next = AirQualitySnapshot(
          locationName: 'Hosur, Tamil Nadu',
          latitude: 12.735,
          longitude: 77.829,
          fetchedAt: DateTime(2026, 12, 30, 10, 0),
          pm25: 18.2,
          pm10: null,
          co: null,
          no2: null,
          so2: null,
          o3: null,
          usAqi: 42,
          europeanAqi: 29,
          hourly: const [],
        );
      final aqp = AirQualityProvider(service: svc, autoFetch: false);
      addTearDown(aqp.dispose);
      await aqp.refresh();

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: aqp,
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const Scaffold(body: AirQualityScreen()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('18.2 µg/m³'), findsOneWidget);
      expect(find.text('Not available'), findsNWidgets(5));
      expect(find.byKey(const Key('aq_chart_aqi')), findsNothing);
      expect(find.textContaining('Hourly US AQI Trend'), findsNothing);
    });
  });

  group('ServiceTechnicianBanner', () {
    testWidgets('renders and animates smoothly without error', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: const Scaffold(body: ServiceTechnicianBanner()),
        ),
      );
      expect(find.byKey(const Key('service_technician_banner')), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('respects reduced motion accessibility flag', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const Scaffold(body: ServiceTechnicianBanner()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('service_technician_banner')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
