import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/models/data_source_mode.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/air_quality_provider.dart';
import 'package:pristine_helio/providers/dashboard_config_provider.dart';
import 'package:pristine_helio/providers/demo_data_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/providers/settings_provider.dart';
import 'package:pristine_helio/providers/weather_provider.dart';
import 'package:pristine_helio/screens/analytics_screen.dart';
import 'package:pristine_helio/screens/devices_screen.dart';
import 'package:pristine_helio/screens/maintenance_screen.dart';
import 'package:pristine_helio/screens/overview_screen.dart';
import 'package:pristine_helio/screens/readings_screen.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:pristine_helio/services/sensor_history_store.dart';
import 'package:pristine_helio/widgets/array_auxiliary_section.dart';
import 'package:pristine_helio/widgets/cleaning_recommendation_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineTransport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Offline in test.',
    );
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    return ConnectionTestResult(
      status: ConnectionDiagnosticStatus.unknownError,
      isSuccess: false,
      title: 'Offline',
      message: 'Offline in test.',
      testedAt: DateTime.now(),
    );
  }

  @override
  void close() {}
}

class _StubFirebaseService implements FirebaseRealtimeService {
  final StreamController<FirebaseDeviceEvent> _controller =
      StreamController<FirebaseDeviceEvent>.broadcast();

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _controller.stream;

  @override
  bool get isStreaming => false;

  @override
  bool get isSolarMonitoringStreaming => false;

  @override
  bool get isDeviceNodeStreaming => false;

  @override
  Future<void> startDeviceNodeStream({
    required FirebaseProjectConfig config,
    required String deviceId,
    String? idToken,
  }) async {}

  @override
  Future<void> stopDeviceNodeStream() async {}

  @override
  List<FirebaseDeviceEvent> parseDeviceNodeTree(
    String deviceId,
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) =>
      const [];

  @override
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async =>
      const [];

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = 500,
  }) async =>
      const [];

  @override
  List<FirebaseDeviceEvent> parseDevicesTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
  }) =>
      const [];

  @override
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) =>
      const [];

  @override
  Future<void> removeDeviceFromCloud({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
  }) async {}

  @override
  Future<FirebaseAuthSession> signInWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<FirebaseAuthSession> signUpWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async {}

  @override
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {}

  @override
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {}

  @override
  Future<void> stopRealtimeStream() async {}

  @override
  Future<void> stopSolarMonitoringStream() async {}

  @override
  Future<void> upsertDeviceMetadata({
    required FirebaseProjectConfig config,
    required String idToken,
    required Esp32Device device,
  }) async {}

  @override
  void dispose() {
    _controller.close();
  }
}

Future<Esp32Provider> _buildProvider({
  bool startDemo = false,
  SensorHistoryStore? historyStore,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = historyStore ?? SensorHistoryStore(persistent: false);
  final demoProvider = DemoDataProvider(
    tickInterval: const Duration(hours: 1),
  );
  final provider = Esp32Provider(
    transport: _OfflineTransport(),
    historyStore: store,
    firebaseService: _StubFirebaseService(),
    demoDataProvider: demoProvider,
  );
  await provider.load();
  if (startDemo) {
    await provider.setDataSourceMode(DataSourceMode.demo);
  }
  return provider;
}

Widget _wrapWithProviders(Esp32Provider esp32, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => SettingsProvider()..load()),
      ChangeNotifierProvider(create: (_) => DashboardConfigProvider()..load()),
      ChangeNotifierProvider(create: (_) => WeatherProvider(autoFetch: false)),
      ChangeNotifierProvider(create: (_) => AirQualityProvider(autoFetch: false)),
      ChangeNotifierProvider<Esp32Provider>.value(value: esp32),
    ],
    child: MaterialApp(
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Phase 3 auxiliary diagnostics & unavailable states', () {
    testWidgets(
      'shows Unavailable for missing light, dust & battery in real hardware mode',
      (tester) async {
        final realReading = SensorReading(
          ambientTemperature: 27.5,
          humidity: 54.0,
          panelTemperature: 39.2,
          panelVoltage: 18.4,
          panelCurrent: 1.25,
          rawPowerValue: 23.0,
          hasUnverifiedElectricalUnits: true,
          receivedAt: DateTime(2026, 12, 29, 12, 0),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ArrayAuxiliarySection(
                  reading: realReading,
                  ratedCapacityKwp: 1.0,
                  isConnected: true,
                  isFreshnessUnverified: true,
                  isSimulated: false,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('array_auxiliary_card')), findsOneWidget);
        expect(find.text('Unavailable'), findsNWidgets(3));
        expect(find.text('No irradiance sensor attached'), findsOneWidget);
        expect(
          find.text('INA226 unit verification pending (no dust sensor)'),
          findsOneWidget,
        );
        expect(find.text('No battery sensor attached'), findsOneWidget);
        expect(find.text('Source: real hardware'), findsOneWidget);
      },
    );

    testWidgets(
      'shows simulated irradiance, estimated soiling (no dust sensor), and battery in Demo Mode',
      (tester) async {
        final demoReading = SensorReading(
          ambientTemperature: 29.0,
          humidity: 52.0,
          solarIrradianceWm2: 800.0,
          panelPower: 0.48,
          batteryVoltage: 12.85,
          batteryCurrent: 2.1,
          batteryPercentage: 84.0,
          receivedAt: DateTime(2026, 12, 29, 12, 0),
          isSimulated: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ArrayAuxiliarySection(
                  reading: demoReading,
                  ratedCapacityKwp: 1.0,
                  isConnected: true,
                  isSimulated: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('800 W/m²'), findsOneWidget);
        expect(find.text('40% est. loss'), findsOneWidget);
        expect(
          find.text('Estimated from yield vs irradiance (no dust sensor)'),
          findsOneWidget,
        );
        expect(find.text('12.85 V · 84%'), findsOneWidget);
        expect(find.text('Charging (2.10 A)'), findsOneWidget);
        expect(find.text('Source: DEMO (simulated)'), findsOneWidget);
      },
    );
  });

  group('Phase 3 multi-factor maintenance rule engine', () {
    test('does not recommend cleaning on a single transient dip', () {
      final now = DateTime.utc(2026, 12, 29, 12, 0);
      final history = <SensorReading>[
        SensorReading(
          solarIrradianceWm2: 800,
          panelPower: 0.72,
          receivedAt: now.subtract(const Duration(minutes: 20)),
          isSimulated: true,
        ),
        SensorReading(
          solarIrradianceWm2: 800,
          panelPower: 0.70,
          receivedAt: now.subtract(const Duration(minutes: 10)),
          isSimulated: true,
        ),
        SensorReading(
          solarIrradianceWm2: 800,
          panelPower: 0.42, // single dip
          receivedAt: now,
          isSimulated: true,
        ),
      ];

      final res = CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.42,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 5,
        isEsp32Connected: true,
        activeChannels: 6,
        irradianceWm2: 800,
        ambientTemperature: 28,
        humidity: 55,
        panelTemperature: 38,
        history: history,
      );

      expect(res.status, CleaningStatus.monitoring);
      expect(res.label, 'MONITORING');
      expect(res.explanation, contains('Only one low reading'));
    });

    test(
      'triggers CLEANING REQUIRED with thermal & humidity reasoning on repeated low yield',
      () {
        final now = DateTime.utc(2026, 12, 29, 12, 0);
        final history = <SensorReading>[
          SensorReading(
            solarIrradianceWm2: 800,
            panelPower: 0.72,
            receivedAt: now.subtract(const Duration(minutes: 30)),
            isSimulated: true,
          ),
          SensorReading(
            solarIrradianceWm2: 800,
            panelPower: 0.44,
            receivedAt: now.subtract(const Duration(minutes: 15)),
            isSimulated: true,
          ),
          SensorReading(
            solarIrradianceWm2: 800,
            panelPower: 0.40,
            receivedAt: now,
            isSimulated: true,
          ),
        ];

        final res = CleaningRecommendationCard.evaluate(
          panelPowerKw: 0.40,
          ratedCapacityKwp: 1.0,
          daysSinceCleaned: 16,
          isEsp32Connected: true,
          activeChannels: 6,
          irradianceWm2: 800,
          ambientTemperature: 34,
          humidity: 80,
          panelTemperature: 49.5,
          history: history,
        );

        expect(res.status, CleaningStatus.cleaningRequired);
        expect(res.label, 'CLEANING REQUIRED');
        expect(res.explanation, contains('warm panel (50 °C)'));
        expect(res.explanation, contains('high humidity (80%)'));
        expect(res.explanation, contains('Dust sensor data is unavailable'));
      },
    );

    test('blocks cleaning claims when INA226 units are unverified', () {
      final res = CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.1,
        ratedCapacityKwp: 1.0,
        daysSinceCleaned: 30,
        isEsp32Connected: true,
        activeChannels: 5,
        electricalUnitsUnverified: true,
      );

      expect(res.status, CleaningStatus.insufficientData);
      expect(res.explanation, contains('electrical sensor units'));
    });
  });

  group('Phase 3 navigation & analytics integration', () {
    testWidgets(
      'Overview weekly summary opens AnalyticsScreen and MaintenanceScreen in Demo Mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final esp32 = await _buildProvider(startDemo: true);
        addTearDown(esp32.dispose);

        await tester.pumpWidget(
          _wrapWithProviders(
            esp32,
            OverviewScreen(onViewCleaningServices: () {}),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('weekly_summary_card')), findsOneWidget);
        expect(find.byKey(const Key('demo_data_banner')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('overview_open_analytics_button')),
        );
        await tester.tap(
          find.byKey(const Key('overview_open_analytics_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(AnalyticsScreen), findsOneWidget);
        expect(find.text('Analytics'), findsOneWidget);
        expect(find.byKey(const Key('demo_data_banner')), findsOneWidget);

        Navigator.of(tester.element(find.byType(AnalyticsScreen))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        await tester.ensureVisible(
          find.byKey(const Key('overview_open_maintenance_button')),
        );
        await tester.tap(
          find.byKey(const Key('overview_open_maintenance_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(MaintenanceScreen), findsOneWidget);
        expect(find.text('Maintenance & Safety Checklist'), findsOneWidget);
      },
    );

    testWidgets(
      'ReadingsScreen shows ArrayAuxiliarySection & opens AnalyticsScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final esp32 = await _buildProvider(startDemo: true);
        addTearDown(esp32.dispose);

        await tester.pumpWidget(
          _wrapWithProviders(esp32, const ReadingsScreen()),
        );
        await tester.pump();

        expect(find.byKey(const Key('array_auxiliary_card')), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('readings_open_analytics_button')),
        );
        await tester.tap(
          find.byKey(const Key('readings_open_analytics_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AnalyticsScreen), findsOneWidget);
      },
    );

    testWidgets(
      'AnalyticsScreen withholds unverified INA226 samples from Voltage/Current charts',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({});
        final historyStore = SensorHistoryStore(persistent: false);
        final now = DateTime.now().toUtc();
        await historyStore.append(
          SensorReading(
            ambientTemperature: 26.2,
            humidity: 55.7,
            panelTemperature: 26.2,
            panelVoltage: 12.0,
            panelCurrent: 0.05,
            rawPowerValue: 0.6,
            receivedAt: now.subtract(const Duration(minutes: 5)),
            hasUnverifiedElectricalUnits: true,
          ),
        );
        await historyStore.append(
          SensorReading(
            ambientTemperature: 26.4,
            humidity: 55.5,
            panelTemperature: 26.5,
            panelVoltage: 12.1,
            panelCurrent: 0.06,
            rawPowerValue: 0.7,
            receivedAt: now,
            hasUnverifiedElectricalUnits: true,
          ),
        );

        final esp32 = await _buildProvider(historyStore: historyStore);
        addTearDown(esp32.dispose);

        await tester.pumpWidget(
          _wrapWithProviders(esp32, const AnalyticsScreen()),
        );
        await tester.pump();

        expect(
          find.text(
            'INA226 unit verification is pending; unverified readings are withheld from scaled V charts.',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'INA226 unit verification is pending; unverified readings are withheld from scaled A charts.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'DevicesScreen displays Demo Mode banner and switches cleanly back to Real Hardware',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final esp32 = await _buildProvider(startDemo: true);
        addTearDown(esp32.dispose);

        await tester.pumpWidget(
          _wrapWithProviders(esp32, const DevicesScreen()),
        );
        await tester.pump();

        expect(find.byKey(const Key('demo_data_banner')), findsOneWidget);
        expect(find.text('Source: DEMO (simulated)'), findsWidgets);

        await esp32.setDataSourceMode(DataSourceMode.realHardware);
        await tester.pump();

        expect(find.byKey(const Key('demo_data_banner')), findsNothing);
        expect(find.text('Source: real hardware'), findsWidgets);
      },
    );

    testWidgets(
      'Mobile viewport (390x844) renders Overview, Readings, Analytics, and Devices cleanly without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final esp32 = await _buildProvider(startDemo: true);
        addTearDown(esp32.dispose);

        for (final screen in <Widget>[
          OverviewScreen(onViewCleaningServices: () {}),
          const ReadingsScreen(),
          const AnalyticsScreen(),
          const DevicesScreen(),
        ]) {
          await tester.pumpWidget(_wrapWithProviders(esp32, screen));
          await tester.pump();
        }
      },
    );
  });
}
