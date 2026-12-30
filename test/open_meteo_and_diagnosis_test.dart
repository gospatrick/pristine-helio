import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/core/theme.dart';
import 'package:pristine_helio/models/air_quality_data.dart';
import 'package:pristine_helio/models/maintenance_record.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/models/solar_diagnosis.dart';
import 'package:pristine_helio/models/weather_data.dart';
import 'package:pristine_helio/providers/air_quality_provider.dart';
import 'package:pristine_helio/providers/cleaning_services_provider.dart';
import 'package:pristine_helio/providers/customer_auth_provider.dart';
import 'package:pristine_helio/providers/dashboard_config_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/providers/settings_provider.dart';
import 'package:pristine_helio/providers/weather_provider.dart';
import 'package:pristine_helio/screens/air_quality_screen.dart';
import 'package:pristine_helio/screens/home_shell.dart';
import 'package:pristine_helio/screens/weather_screen.dart';
import 'package:pristine_helio/services/customer_auth_service.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/open_meteo_air_quality_service.dart';
import 'package:pristine_helio/services/open_meteo_weather_service.dart';
import 'package:pristine_helio/services/solar_diagnosis_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeWeatherService implements OpenMeteoWeatherService {
  WeatherSnapshot? nextSnapshot;
  OpenMeteoException? nextError;
  int calls = 0;

  @override
  Future<WeatherSnapshot> fetchWeather({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  }) async {
    calls++;
    if (nextError != null) throw nextError!;
    return nextSnapshot!;
  }
}

class _FakeAirQualityService implements OpenMeteoAirQualityService {
  AirQualitySnapshot? nextSnapshot;
  OpenMeteoException? nextError;
  int calls = 0;

  @override
  Future<AirQualitySnapshot> fetchAirQuality({
    double latitude = HosurLocation.latitude,
    double longitude = HosurLocation.longitude,
    String locationName = HosurLocation.displayName,
  }) async {
    calls++;
    if (nextError != null) throw nextError!;
    return nextSnapshot!;
  }
}

class _StubEsp32Transport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(Esp32ErrorType.network, 'Offline');
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    return ConnectionTestResult(
      status: ConnectionDiagnosticStatus.unknownError,
      isSuccess: false,
      title: 'Offline',
      message: 'Offline',
      testedAt: DateTime.now(),
    );
  }

  @override
  void close() {}
}

class _StubAuthService implements CustomerAuthService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WeatherSnapshot _sampleWeather({
  double temp = 24.5,
  double humidity = 68,
  double radiation = 320,
  double cloud = 90,
  double wind = 14.2,
  double precip = 0.0,
}) {
  final base = DateTime(2026, 12, 30, 10, 0);
  return WeatherSnapshot(
    temperatureC: temp,
    relativeHumidityPct: humidity,
    apparentTemperatureC: temp + 0.5,
    windSpeedKmh: wind,
    windDirectionDeg: 85,
    cloudCoverPct: cloud,
    precipitationMm: precip,
    weatherCode: cloud >= 80 ? 3 : 1,
    shortwaveRadiationWm2: radiation,
    uvIndex: 4.2,
    tempMaxC: 27.0,
    tempMinC: 17.5,
    sunrise: DateTime(2026, 12, 30, 6, 38),
    sunset: DateTime(2026, 12, 30, 18, 02),
    uvIndexMax: 7.5,
    observationTime: base,
    fetchedAt: base,
    hourly: List.generate(
      24,
      (i) => HourlyWeatherPoint(
        time: base.add(Duration(hours: i)),
        temperatureC: 20.0 + (i % 12) * 0.6,
        humidityPct: 55.0 + (i % 8) * 3.0,
        shortwaveRadiationWm2: i < 8 ? 150.0 + i * 70 : 0.0,
        windSpeedKmh: 10.0 + i * 0.3,
        precipitationProbabilityPct: (i * 4).clamp(0, 80).toDouble(),
        cloudCoverPct: cloud,
      ),
    ),
  );
}

AirQualitySnapshot _sampleAq() {
  final base = DateTime(2026, 12, 30, 10, 0);
  return AirQualitySnapshot(
    pm25: 14.2,
    pm10: 26.8,
    co: 190.0,
    no2: 12.4,
    so2: 4.1,
    o3: 74.0,
    usAqi: 42.0,
    europeanAqi: 29.0,
    observationTime: base,
    fetchedAt: base,
    hourly: List.generate(
      24,
      (i) => HourlyAirQualityPoint(
        time: base.add(Duration(hours: i)),
        pm25: 12.0 + (i % 6),
        pm10: 22.0 + (i % 8),
        co: 180.0 + i,
        no2: 10.0 + (i % 5),
        so2: 3.5 + (i % 3) * 0.4,
        o3: 65.0 + (i % 10),
        usAqi: 38.0 + (i % 12),
        europeanAqi: 25.0 + (i % 10),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Open-Meteo Weather & Air Quality Models', () {
    test('WeatherSnapshot parses official Open-Meteo JSON and handles nulls & cache round-trip', () {
      final json = {
        'latitude': 12.759,
        'longitude': 77.842,
        'current': {
          'time': '2026-12-30T10:15',
          'temperature_2m': 23.6,
          'relative_humidity_2m': 72,
          'apparent_temperature': 24.1,
          'wind_speed_10m': 17.3,
          'wind_direction_10m': 86,
          'cloud_cover': 100,
          'precipitation': 0.05,
          'weather_code': 51,
          'shortwave_radiation': 377.0,
          'uv_index': 5.3,
        },
        'daily': {
          'temperature_2m_max': [26.8],
          'temperature_2m_min': [17.9],
          'sunrise': ['2026-12-30T06:38'],
          'sunset': ['2026-12-30T18:02'],
          'uv_index_max': [7.1],
        },
        'hourly': {
          'time': ['2026-12-30T10:00', '2026-12-30T11:00'],
          'temperature_2m': [23.6, null],
          'relative_humidity_2m': [72, 69],
          'shortwave_radiation': [377.0, 512.0],
          'wind_speed_10m': [17.3, 15.0],
          'precipitation_probability': [15, 5],
          'cloud_cover': [100, 75],
        },
      };

      final snap = WeatherSnapshot.fromOpenMeteoJson(json);
      expect(snap.locationName, HosurLocation.displayName);
      expect(snap.temperatureC, 23.6);
      expect(snap.relativeHumidityPct, 72);
      expect(snap.shortwaveRadiationWm2, 377.0);
      expect(snap.conditionLabel, 'Light drizzle');
      expect(snap.windDirectionLabel, contains('E'));
      expect(snap.hourly.length, 2);
      expect(snap.hourly[1].temperatureC, isNull);

      final cached = WeatherSnapshot.fromCacheJson(snap.toCacheJson());
      expect(cached.isFromCache, isTrue);
      expect(cached.temperatureC, 23.6);
      expect(cached.shortwaveRadiationWm2, 377.0);
      expect(cached.hourly.length, 2);
    });

    test('AirQualitySnapshot parses US/European AQI, classifies accurately, and caches cleanly', () {
      final json = {
        'latitude': 12.75,
        'longitude': 77.85,
        'current': {
          'time': '2026-12-30T10:00',
          'pm2_5': 15.2,
          'pm10': 29.0,
          'carbon_monoxide': 210.0,
          'nitrogen_dioxide': 14.5,
          'sulphur_dioxide': 5.2,
          'ozone': 80.0,
          'us_aqi': 45,
          'european_aqi': 31,
        },
        'hourly': {
          'time': ['2026-12-30T10:00', '2026-12-30T11:00', '2026-12-30T12:00'],
          'pm2_5': [15.2, 16.0, 14.0],
          'pm10': [29.0, 31.0, 27.0],
          'us_aqi': [45, 50, 56],
          'european_aqi': [31, 32, 33],
        },
      };

      final snap = AirQualitySnapshot.fromOpenMeteoJson(json);
      expect(snap.pm25, 15.2);
      expect(snap.pm10, 29.0);
      expect(snap.co, 210.0);
      expect(snap.no2, 14.5);
      expect(snap.so2, 5.2);
      expect(snap.o3, 80.0);
      expect(snap.classify(AqiStandard.usAqi).categoryLabel, 'Good');
      expect(snap.classify(AqiStandard.europeanAqi).categoryLabel, 'Fair');
      expect(snap.forecastTrendSummary(AqiStandard.usAqi), contains('rise'));

      final cached = AirQualitySnapshot.fromCacheJson(snap.toCacheJson());
      expect(cached.isFromCache, isTrue);
      expect(cached.usAqi, 45);
      expect(cached.europeanAqi, 31);
    });
  });

  group('WeatherProvider & AirQualityProvider caching and failure handling', () {
    test('retains cached weather and AQI when API fails offline', () async {
      final wSvc = _FakeWeatherService()..nextSnapshot = _sampleWeather();
      final aqSvc = _FakeAirQualityService()..nextSnapshot = _sampleAq();

      final wp = WeatherProvider(service: wSvc, autoFetch: false);
      final aqp = AirQualityProvider(service: aqSvc, autoFetch: false);
      addTearDown(wp.dispose);
      addTearDown(aqp.dispose);

      await wp.refresh();
      await aqp.refresh();
      expect(wp.hasData, isTrue);
      expect(aqp.hasData, isTrue);
      expect(wp.isShowingCachedData, isFalse);

      // Simulate offline API error — must keep last valid cached snapshot
      wSvc.nextError = const OpenMeteoException('No internet', isNetworkError: true);
      aqSvc.nextError = const OpenMeteoException('Timed out', isTimeout: true);
      await wp.refresh();
      await aqp.refresh();

      expect(wp.error, contains('No internet'));
      expect(wp.isShowingCachedData, isTrue);
      expect(wp.snapshot?.temperatureC, 24.5);

      expect(aqp.error, contains('Timed out'));
      expect(aqp.isShowingCachedData, isTrue);
      expect(aqp.snapshot?.usAqi, 42.0);
    });
  });

  group('SolarDiagnosisEngine evidence-based rules', () {
    test('does NOT recommend cleaning when output is low due to cloudy weather', () {
      final report = SolarDiagnosisEngine.analyze(
        currentReading: SensorReading(
          panelVoltage: 310,
          panelCurrent: 4.0,
          powerWatts: 1240,
          receivedAt: DateTime(2026, 12, 30, 11, 0),
        ),
        history: const [],
        isEsp32Connected: true,
        weather: _sampleWeather(radiation: 220, cloud: 95),
        ratedCapacityKwp: 5.0,
        now: DateTime(2026, 12, 30, 11, 0),
      );

      expect(report.dustStatusLabel, 'Dust status unavailable');
      expect(
        report.factors.any(
          (f) => f.category == DiagnosisCauseCategory.reducedSunlight,
        ),
        isTrue,
      );
      expect(
        report.recommendations.any(
          (r) => r.title.toLowerCase().contains('reassess output'),
        ),
        isTrue,
      );
      expect(
        report.recommendations.any(
          (r) => r.title.toLowerCase().startsWith('inspect panel cleanliness'),
        ),
        isFalse,
      );
    });

    test('flags possible dust accumulation under strong clear sun with low verified output', () {
      final report = SolarDiagnosisEngine.analyze(
        currentReading: SensorReading(
          panelVoltage: 340,
          panelCurrent: 5.0,
          powerWatts: 1700,
          receivedAt: DateTime(2026, 12, 30, 12, 30),
        ),
        history: const [],
        isEsp32Connected: true,
        weather: _sampleWeather(radiation: 850, cloud: 10),
        ratedCapacityKwp: 5.0,
        now: DateTime(2026, 12, 30, 12, 30),
      );

      expect(report.dustStatusLabel, 'Dust status unavailable');
      expect(
        report.factors.any(
          (f) => f.category == DiagnosisCauseCategory.dustAccumulation,
        ),
        isTrue,
      );
      expect(
        report.recommendations.any(
          (r) => r.title.toLowerCase().contains('cleanliness'),
        ),
        isTrue,
      );
      expect(report.unknownSpecs, contains('Panel orientation (azimuth): Unknown'));
      expect(report.unknownSpecs, contains('Panel tilt angle: Unknown'));
    });

    test('detects high panel temperature, zero-current electrical issue, and cleaning impact', () {
      final cleanTime = DateTime(2026, 12, 27, 9, 0);
      final report = SolarDiagnosisEngine.analyze(
        currentReading: SensorReading(
          panelVoltage: 360,
          panelCurrent: 0.0,
          powerWatts: 0.0,
          panelTemperature: 58.0,
          receivedAt: DateTime(2026, 12, 30, 12, 0),
        ),
        history: [
          SensorReading(
            panelVoltage: 350,
            panelCurrent: 5.0,
            powerWatts: 1750,
            receivedAt: cleanTime.subtract(const Duration(days: 1)),
          ),
          SensorReading(
            panelVoltage: 360,
            panelCurrent: 7.0,
            powerWatts: 2520,
            receivedAt: cleanTime.add(const Duration(days: 1)),
          ),
        ],
        isEsp32Connected: true,
        weather: _sampleWeather(radiation: 780, cloud: 15),
        ratedCapacityKwp: 5.0,
        maintenanceRecords: [
          MaintenanceRecord(
            id: 'm1',
            timestamp: cleanTime,
            action: 'Panel Cleaning',
            notes: 'Removed dust layer',
          ),
        ],
        now: DateTime(2026, 12, 30, 12, 0),
      );

      expect(
        report.factors.any(
          (f) => f.category == DiagnosisCauseCategory.highTemperature,
        ),
        isTrue,
      );
      expect(
        report.factors.any(
          (f) => f.category == DiagnosisCauseCategory.electricalIssue,
        ),
        isTrue,
      );
      expect(report.cleaningImpact, isNotNull);
      expect(report.cleaningImpact!.avgPowerAfterW, greaterThan(report.cleaningImpact!.avgPowerBeforeW));
    });

    test('never substitutes Open-Meteo values for missing ESP32 hardware readings', () {
      final report = SolarDiagnosisEngine.analyze(
        currentReading: null,
        history: const [],
        isEsp32Connected: false,
        weather: _sampleWeather(radiation: 600, cloud: 20),
        ratedCapacityKwp: 5.0,
      );

      expect(report.hardwareAvailable, isFalse);
      expect(report.actualPowerW, isNull);
      expect(report.panelTemperatureC, isNull);
      expect(report.dustStatusLabel, 'Dust status unavailable');
    });
  });

  testWidgets(
    'Overview renders simplified live summary, Cloud Coverage, walking technician, pollutant-only Air Quality, Weather screen, and live Firebase separation',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final wSvc = _FakeWeatherService()..nextSnapshot = _sampleWeather();
      final aqSvc = _FakeAirQualityService()..nextSnapshot = _sampleAq();
      final wp = WeatherProvider(service: wSvc, autoFetch: false);
      final aqp = AirQualityProvider(service: aqSvc, autoFetch: false);
      final esp32 = Esp32Provider(transport: _StubEsp32Transport());
      await wp.refresh();
      await aqp.refresh();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider()),
            ChangeNotifierProvider(create: (_) => DashboardConfigProvider()),
            ChangeNotifierProvider.value(value: wp),
            ChangeNotifierProvider.value(value: aqp),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(
              create: (_) => CustomerAuthProvider(service: _StubAuthService()),
            ),
            ChangeNotifierProvider(
              create: (_) => CleaningServicesProvider(
                allowDevelopmentSamples: true,
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const HomeShell(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Simplified Overview hides model-generated diagnosis and shows clear cards
      expect(find.byKey(const Key('live_solar_summary_card')), findsOneWidget);
      expect(find.byKey(const Key('cloud_coverage_card')), findsOneWidget);
      expect(find.byKey(const Key('service_technician_banner')), findsOneWidget);
      expect(find.byKey(const Key('solar_performance_diagnosis_section')), findsNothing);
      expect(find.text('Nominal voltage: 12 V'), findsWidgets);
      expect(find.text('Dust information is unavailable.'), findsOneWidget);
      expect(find.text('Waiting for device data'), findsWidgets);

      // Push live changing Firebase SolarMonitoring values and verify real-time UI update
      await esp32.ingestSolarMonitoringUpdate(
        '/',
        {
          'SHT31': {'temperature': 29.4, 'humidity': 55.0},
          'DS18B20': {'temperature': 41.2},
          'INA226': {'voltage': 18.5, 'current': 1.2, 'power': 22.2},
        },
        isInitial: true,
      );
      await esp32.ingestSolarMonitoringUpdate(
        '/DS18B20/temperature',
        46.5,
      );
      await tester.pump();
      expect(find.textContaining('46.5'), findsWidgets);

      // Navigate to Weather Details screen
      await tester.ensureVisible(find.byKey(const Key('open_weather_screen_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('open_weather_screen_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(WeatherMonitoringScreen), findsOneWidget);
      expect(find.text('Hosur Weather Forecast'), findsOneWidget);
      expect(find.textContaining('Open-Meteo.com'), findsWidgets);

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Navigate to dedicated pollutant-only Air Quality tab
      final navRail = find.byKey(const Key('pristine_nav_rail'));
      await tester.tap(find.descendant(of: navRail, matching: find.text('Air Quality')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(AirQualityScreen), findsOneWidget);
      expect(find.byKey(const Key('aq_non_cpcb_disclaimer')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_pm25')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_pm10')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_co')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_no2')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_so2')), findsOneWidget);
      expect(find.byKey(const Key('pollutant_card_o3')), findsOneWidget);
      expect(find.byKey(const Key('aq_chart_pm25')), findsOneWidget);
      expect(find.byKey(const Key('aq_chart_pm10')), findsOneWidget);
      expect(find.byKey(const Key('aq_chart_comparison')), findsOneWidget);

      // AQI summary and Hourly US AQI Trend chart must be removed
      expect(find.byKey(const Key('aq_chart_aqi')), findsNothing);
      expect(find.byKey(const Key('aq_overall_value')), findsNothing);
    },
  );
}
